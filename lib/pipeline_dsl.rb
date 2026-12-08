# frozen_string_literal: true

require_relative 'configurator'

module HockeyCollector
  class Pipeline
    def self.pipeline(name, &block)
      raise Configurator::Error, 'Define a pipeline block' unless block

      new(name).tap(&block)
    end

    def initialize(name)
      @name = name
      @urls, @fields, @filters, @exports = [], {}, [], {}
    end

    def source(*urls, card:)
      @urls.concat(urls)
      @card = card
    end

    def extract
      yield self
    end

    def field(name, selector:, type:, attribute: nil)
      key = name.to_s
      raise Configurator::Error, "Duplicate field: #{key}" if @fields.key?(key)

      @fields[key] = { 'selector' => selector, 'type' => type.to_s, 'attribute' => attribute }
    end

    def filter(name, &predicate)
      raise Configurator::Error, "Missing filter block for #{name}" unless predicate

      @filters << [name.to_sym, predicate]
    end

    def save_to(adapter, path:, table:)
      @database = { 'adapter' => adapter.to_s, 'path' => path, 'table' => table }
    end

    def export(format, path:)
      @exports[format.to_s] = path
    end

    def configure(base, root:, offline: false)
      Configurator.new({
        'application' => base.fetch('application').merge('name' => @name),
        'source' => base.fetch('source').merge('urls' => @urls, 'card' => @card, 'fields' => @fields),
        'database' => @database,
        'exports' => @exports
      }, root: root, filters: @filters, offline: offline)
    end
  end
end
