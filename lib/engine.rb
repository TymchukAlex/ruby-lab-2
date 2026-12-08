# frozen_string_literal: true

require 'csv'
require 'json'
require 'logger'
require 'tempfile'
require 'thread'
require_relative 'configurator'
require_relative 'simple_website_parser'
require_relative 'database_connector'

module HockeyCollector
  class Engine
    Error = Class.new(StandardError)

    def initialize(config, fetcher: nil)
      @config = config
      @parser = SimpleWebsiteParser.new(config, fetcher: fetcher)
    end

    def run
      FileUtils.mkdir_p(File.dirname(@config.log_path))
      @log = Logger.new(@config.log_path, level: @config.log_level)
      @log.info("Start #{@config.name}")
      pages = collect
      total = pages.sum(&:size)
      collection = ItemCollection.new(pages.flat_map(&:to_a))
      selected = ItemCollection.new(collection.select do |season|
        @config.filters.all? { |field, predicate| predicate.call(season.public_send(field)) }
      end.sort_by { |season| [-season.win_rate, -season.goal_diff, season.team, season.season] })

      database = DatabaseConnector.new(@config)
      database.save(selected)
      @config.exports.each { |format, path| export(selected, format, path) }
      summary = { fetched: total, unique: collection.size, selected: selected.size,
                  stored: database.all.size, items: selected.to_a }
      @log.info("Finish fetched=#{total} unique=#{collection.size} selected=#{selected.size} stored=#{summary.fetch(:stored)}")
      summary
    rescue StandardError => e
      @log&.error("#{e.class}: #{e.message}")
      raise
    ensure
      database&.close
      @log&.close
    end

    private

    def collect
      jobs = Queue.new
      @config.urls.each_with_index { |url, index| jobs.push([index, url]) }
      jobs.close
      workers = Array.new([@config.workers, @config.urls.size].min) do |number|
        Thread.new do
          results = []
          while (job = jobs.pop)
            index, url = job
            @log.info("worker=#{number + 1} source=#{url}")
            begin
              page = @parser.parse(url)
              @log.info("worker=#{number + 1} parsed=#{page.size} source=#{url}")
              results << [index, page]
            rescue SimpleWebsiteParser::Error => e
              @log.warn("worker=#{number + 1} source=#{url} error=#{e.message}")
              results << [index, e]
            end
          end
          results
        end
      end

      ordered = workers.flat_map(&:value).sort_by(&:first).map(&:last)
      errors = ordered.grep(SimpleWebsiteParser::Error)
      raise Error, errors.map(&:message).join(' | ') unless errors.empty?

      ordered
    end

    def export(collection, format, path)
      records = collection.records
      FileUtils.mkdir_p(File.dirname(path))
      Tempfile.create(['export-', '.tmp'], File.dirname(path), encoding: 'UTF-8') do |file|
        case format
        when 'json' then file.puts(JSON.pretty_generate(records))
        when 'yaml' then file.write(YAML.dump(records.map { |record| record.transform_keys(&:to_s) }))
        when 'csv'
          csv = CSV.new(file)
          csv << %w[team season wins win_rate goal_diff source_url fetched_at]
          records.each { |record| csv << record.values }
        end
        file.close
        File.rename(file.path, path)
      end
      @log.info("Export #{format} to #{path}")
    end
  end
end
