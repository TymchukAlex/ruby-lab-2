# frozen_string_literal: true

require 'net/http'
require 'time'
require_relative 'item'

module HockeyCollector
  class SimpleWebsiteParser
    Error = Class.new(StandardError)

    def initialize(config, fetcher: nil)
      @config = config
      @fetcher = fetcher || method(:fetch)
    end

    def parse(url)
      document = Nokogiri::HTML(@fetcher.call(url))
      rows = document.css(@config.card)
      raise Error, "No team rows at #{url} (#{@config.card})" if rows.empty?

      timestamp = Time.now.utc.iso8601(6)
      ItemCollection.new(rows.each_with_index.map do |row, index|
        values = @config.fields.to_h do |name, rules|
          cell = row.at_css(rules.fetch(:selector))
          raw = rules[:attribute] ? cell&.[](rules[:attribute]) : cell&.text
          raise Error, "Missing #{name} in row #{index + 1} at #{url}" if raw.nil? || raw.strip.empty?

          [name.to_sym, convert(raw.strip, rules.fetch(:type))]
        end
        Item.new(**values, source_url: url, fetched_at: timestamp)
      end)
    rescue Timeout::Error, SocketError, SystemCallError, IOError, Net::HTTPBadResponse, OpenSSL::SSL::SSLError, ArgumentError => e
      raise Error, "#{url}: #{e.class}: #{e.message}"
    end

    private

    def fetch(url)
      uri = URI.parse(url)
      response = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.is_a?(URI::HTTPS),
                                 open_timeout: @config.timeout, read_timeout: @config.timeout, max_retries: 0) do |http|
        http.get(uri.request_uri, 'User-Agent' => 'RubyHockeyLab/1.0', 'Accept' => 'text/html')
      end
      raise Error, "HTTP #{response.code} at #{url}" unless response.is_a?(Net::HTTPSuccess)

      response.body
    end

    def convert(value, type)
      case type
      when 'text' then value.gsub(/[[:space:]]+/, ' ')
      when 'year', 'count', 'integer' then Integer(value, 10)
      when 'ratio'
        match = /\A([01])(?:\.(\d{1,3}))?\z/.match(value)
        raise ArgumentError, "Invalid win rate: #{value}" unless match

        match[1].to_i * 1000 + match[2].to_s.ljust(3, '0').to_i
      end
    end
  end
end
