# frozen_string_literal: true

require 'yaml'
require 'uri'
require 'nokogiri'

module HockeyCollector
  class Configurator
    Error = Class.new(ArgumentError)
    TYPES = %w[team season wins win_rate goal_diff].zip(%w[text year count ratio integer]).to_h.freeze
    FORMATS = %w[json csv yaml].freeze
    LEVELS = %w[debug info warn error].freeze

    attr_reader :name, :urls, :timeout, :workers, :card, :fields, :filters, :table, :database, :exports, :log_level, :log_path

    def self.read(path)
      document = YAML.safe_load_file(path)
      raise Error, 'YAML configuration must be a mapping' unless document.is_a?(Hash)

      document
    rescue Psych::Exception, SystemCallError => e
      raise Error, "Cannot read configuration: #{e.message}"
    end

    def initialize(settings, root:, filters: nil, offline: false)
      @offline = offline
      app = settings.fetch('application')
      source = settings.fetch('source')
      storage = settings.fetch('database')
      @name = required_text(app.fetch('name'), 'application name')
      @log_level = app.fetch('log_level')
      raise Error, 'Invalid log level' unless LEVELS.include?(@log_level)

      @log_path = output_path(root, app.fetch('log_path'), 'logs', ['.log'])
      raw_urls = source.fetch('urls')
      raise Error, 'Specify at least one source URL' unless raw_urls.is_a?(Array) && !raw_urls.empty?

      @urls = raw_urls.map { |url| validate_url(url) }.uniq.freeze
      @timeout = bounded_integer(source.fetch('timeout'), 1..30, 'timeout')
      @workers = bounded_integer(source.fetch('workers'), 1..8, 'workers')
      @card = selector(source.fetch('card'))
      @fields = validate_fields(source.fetch('fields')).freeze

      raise Error, 'Only SQLite is supported' unless storage.fetch('adapter') == 'sqlite'

      @table = storage.fetch('table')
      raise Error, 'Invalid SQLite table name' unless @table.is_a?(String) && @table.match?(/\A[a-zA-Z_][a-zA-Z_0-9]*\z/)

      @database = output_path(root, storage.fetch('path'), 'data', %w[.db .sqlite3])
      raw_exports = settings.fetch('exports')
      raise Error, 'Specify at least one export' unless raw_exports.is_a?(Hash) && !raw_exports.empty?

      @exports = raw_exports.to_h do |format, path|
        raise Error, "Unsupported export: #{format}" unless FORMATS.include?(format)

        suffixes = format == 'yaml' ? %w[.yaml .yml] : [".#{format}"]
        [format, output_path(root, path, 'output', suffixes)]
      end.freeze
      @filters = (filters || default_filters(settings.fetch('selection'))).freeze
      raise Error, 'Invalid filter' unless @filters.all? { |field, predicate| TYPES.key?(field.to_s) && predicate.respond_to?(:call) }

      freeze
    rescue KeyError, TypeError, NoMethodError => e
      raise Error, "Incomplete configuration: #{e.message}"
    end

    private

    def required_text(value, label)
      raise Error, "Invalid #{label}" unless value.is_a?(String) && !value.strip.empty?

      value
    end

    def bounded_integer(value, range, label)
      raise Error, "Invalid #{label}" unless value.is_a?(Integer) && range.cover?(value)

      value
    end

    def validate_url(url)
      uri = URI.parse(required_text(url, 'source URL'))
      unless uri.is_a?(URI::HTTP) && uri.host && !uri.userinfo && !uri.fragment
        raise Error, "Invalid source URL: #{url}"
      end

      uri.to_s
    rescue URI::InvalidURIError
      raise Error, "Invalid source URL: #{url}"
    end

    def selector(value)
      value = required_text(value, 'CSS selector')
      Nokogiri::CSS.xpath_for(value)
      value
    rescue Nokogiri::CSS::SyntaxError => e
      raise Error, "Invalid CSS selector: #{e.message}"
    end

    def validate_fields(fields)
      raise Error, 'Define every required season field exactly once' unless fields.is_a?(Hash) && fields.keys.sort == TYPES.keys.sort

      fields.to_h do |name, rules|
        raise Error, "Invalid field parameters for #{name}" unless rules.is_a?(Hash) && rules['type'] == TYPES.fetch(name)

        attribute = rules['attribute']
        if attribute && !(attribute.is_a?(String) && attribute.match?(/\A[a-zA-Z_][a-zA-Z0-9_:-]*\z/))
          raise Error, "Invalid HTML attribute for #{name}"
        end
        [name, { selector: selector(rules.fetch('selector')), attribute: attribute, type: rules.fetch('type') }.freeze]
      end
    end

    def default_filters(selection)
      rate = bounded_integer(selection.fetch('min_win_rate'), 0..1000, 'minimum win rate')
      difference = bounded_integer(selection.fetch('min_goal_diff'), -1000..1000, 'minimum goal differential')
      [[:win_rate, ->(value) { value >= rate }], [:goal_diff, ->(value) { value >= difference }]]
    end

    def output_path(root, path, directory, suffixes)
      path = required_text(path, 'file path').tr('\\', '/')
      parts = path.split('/', -1)
      if parts.size < 2 || parts.first != directory || parts.any? { |part| part.empty? || part.match?(/\A(?:\.|\.\.)\z|[:*?"<>|]/) } ||
         !suffixes.include?(File.extname(path))
        raise Error, "Invalid path under #{directory}/: #{path}"
      end

      parts.insert(1, 'offline') if @offline
      File.expand_path(parts.join('/'), root)
    end
  end
end
