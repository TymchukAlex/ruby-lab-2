# frozen_string_literal: true

require 'optparse'
require_relative 'lib/engine'
require_relative 'dsl/seasons'

root = __dir__
mode = :dsl
offline = false
config_path = File.join(root, 'config', 'settings.yml')
options = OptionParser.new do |flags|
  flags.banner = 'Usage: ruby main.rb [--dsl | --yaml] [--offline] [--settings FILE]'
  flags.on('--dsl', 'Run the Ruby DSL (default)') { mode = :dsl }
  flags.on('--yaml', 'Run from YAML only') { mode = :yaml }
  flags.on('--offline', 'Use the bundled HTML samples') { offline = true }
  flags.on('--settings FILE', 'Use a different YAML file') { |path| config_path = path }
end

begin
  options.parse!
  raise OptionParser::InvalidArgument, ARGV.join(' ') unless ARGV.empty?

  settings = HockeyCollector::Configurator.read(config_path)
  config = if mode == :dsl
             HockeyCollector::SEASONS_PIPELINE.configure(settings, root: root, offline: offline)
           else
             HockeyCollector::Configurator.new(settings, root: root, offline: offline)
           end

  fetcher = if offline
              fixtures = {
                'https://www.scrapethissite.com/pages/forms/' => 'page1.html',
                'https://www.scrapethissite.com/pages/forms/?page_num=2' => 'page2.html'
              }
              ->(url) {
                fixture = fixtures[url]
                raise HockeyCollector::SimpleWebsiteParser::Error, "No offline sample for #{url}" unless fixture

                File.read(File.join(root, 'test', 'fixtures', fixture), encoding: 'UTF-8')
              }
            end

  puts "#{config.name} | #{mode.to_s.upcase} (#{offline ? 'offline HTML samples' : 'live HTTPS'})"
  result = HockeyCollector::Engine.new(config, fetcher: fetcher).run
  puts "Fetched: #{result[:fetched]} | Unique: #{result[:unique]} | Selected: #{result[:selected]} | SQLite rows: #{result[:stored]}"
  result.fetch(:items).first(5).each do |season|
    puts format('%s %d | %.1f%% wins | %+d goal diff', season.team, season.season, season.win_rate / 10.0, season.goal_diff)
  end
  puts "Database: #{config.database}"
  config.exports.each { |format, path| puts "#{format.upcase}: #{path}" }
  puts "Log: #{config.log_path}"
rescue OptionParser::ParseError, HockeyCollector::Configurator::Error, HockeyCollector::Engine::Error,
       HockeyCollector::DatabaseConnector::Error, SystemCallError => e
  warn "Collection failed: #{e.message}"
  warn "Log: #{config.log_path}" if config
  exit 1
end
