# frozen_string_literal: true

require 'minitest/autorun'
require 'socket'
require 'timeout'
require 'tmpdir'
require_relative '../lib/engine'
require_relative '../dsl/seasons'

class HockeyCollectorTest < Minitest::Test
  include HockeyCollector
  ROOT = File.expand_path('..', __dir__)

  def setup
    @settings = Configurator.read(File.join(ROOT, 'config', 'settings.yml'))
  end

  def test_item_collection_search_filter_sort_and_deduplication
    config = Configurator.new(@settings, root: ROOT)
    items = parser(config).parse(config.urls.first)
    assert_equal 3, items.size
    assert_equal 'Harbour Owls', items.find { |item| item.wins == 49 }.team
    assert_equal [425, 550, 613], items.sort_by(&:win_rate).map(&:win_rate)
    assert_equal 2, items.select { |item| item.win_rate >= 550 }.size
    assert_same items, items.add(items.first)
    assert_equal 3, items.size
    assert_raises(ArgumentError) { items.add({}) }
    assert_empty ItemCollection.new.records
  end

  def test_parser_extracts_team_stats_and_source_url
    config = Configurator.new(@settings, root: ROOT)
    item = parser(config).parse(config.urls.last).first
    assert_equal 'Harbour Owls', item.team
    assert_equal 1991, item.season
    assert_equal 525, item.win_rate
    assert_equal 35, item.goal_diff
    assert_equal config.urls.last, item.source_url
    assert_match(/Z\z/, item.fetched_at)
  end

  def test_parser_reports_missing_cards_and_required_fields
    config = Configurator.new(@settings, root: ROOT)
    ['<h1>No products</h1>', '<table><tr class="team"></tr></table>'].each do |html|
      instance = SimpleWebsiteParser.new(config, fetcher: ->(_) { html })
      assert_raises(SimpleWebsiteParser::Error) { instance.parse(config.urls.first) }
    end
  end

  def test_configuration_rejects_bad_source_selector_storage_and_output
    mutations = [
      ->(s) { s['source']['urls'] = ['file:///tmp/local.html'] },
      ->(s) { s['source']['fields']['team']['selector'] = 'a[' },
      ->(s) { s['source']['fields'].clear },
      ->(s) { s['database']['adapter'] = 'other' },
      ->(s) { s['database']['table'] = 'invalid table' },
      ->(s) { s['exports'] = { 'xml' => 'output/books.xml' } },
      ->(s) { s['exports']['json'] = 'output/../books.json' }
    ]
    mutations.each do |mutate|
      copy = Configurator.read(File.join(ROOT, 'config', 'settings.yml'))
      mutate.call(copy)
      assert_raises(Configurator::Error) { Configurator.new(copy, root: ROOT) }
    end
  end

  def test_dsl_builds_configuration_and_rejects_missing_source_and_repeated_fields
    config = SEASONS_PIPELINE.configure(@settings, root: ROOT)
    assert_equal 2, config.urls.size
    assert_equal 'tr.team', config.card
    assert_equal %i[win_rate goal_diff], config.filters.map(&:first)
    assert_equal %w[json csv yaml], config.exports.keys
    assert_raises(Configurator::Error) { Pipeline.pipeline('Empty') { |_| }.configure(@settings, root: ROOT) }
    assert_raises(Configurator::Error) do
      Pipeline.pipeline('Duplicate') do |pipeline|
        2.times { pipeline.field :team, selector: 'td.name', type: :text }
      end
    end
  end

  def test_dsl_pipeline_filters_exports_and_upserts
    Dir.mktmpdir do |root|
      config = SEASONS_PIPELINE.configure(@settings, root: root)
      2.times do
        result = Engine.new(config, fetcher: method(:fixture)).run
        assert_equal [6, 6, 2, 2], result.values_at(:fetched, :unique, :selected, :stored)
      end
      records = JSON.parse(File.read(config.exports.fetch('json')))
      assert_equal [613, 575], records.map { |record| record.fetch('win_rate') }
      assert_equal [73, 81], records.map { |record| record.fetch('goal_diff') }
      assert_equal records, YAML.safe_load_file(config.exports.fetch('yaml'))
      assert_equal 2, CSV.read(config.exports.fetch('csv'), headers: true).size
      store = DatabaseConnector.new(config)
      assert_equal records.map { |record| record.values_at('team', 'season') }, store.all.map(&:key)
    ensure
      store&.close
    end
  end

  def test_database_upsert_updates_a_book_without_overwriting_newer_data
    Dir.mktmpdir do |root|
      config = Configurator.new(@settings, root: root)
      book = parser(config).parse(config.urls.first).first
      store = DatabaseConnector.new(config)
      store.save([book])
      later = Item.new(**book.to_h.merge(wins: 99, fetched_at: '2099-01-01T00:00:00Z'))
      store.save([later])
      store.save([book])
      assert_equal 1, store.all.size
      assert_equal 99, store.all.first.wins
    ensure
      store&.close
    end
  end

  def test_network_failure_logs_error_without_publishing_partial_results
    Dir.mktmpdir do |root|
      config = Configurator.new(@settings, root: root)
      fail_one_page = ->(url) { url == config.urls.last ? raise(SocketError, 'network test') : fixture(url) }
      assert_raises(Engine::Error) { Engine.new(config, fetcher: fail_one_page).run }
      assert_includes File.read(config.log_path), 'network test'
      refute File.exist?(config.database)
      refute File.exist?(config.exports.fetch('json'))
    end
  end

  def test_two_workers_fetch_two_pages_over_real_http
    Dir.mktmpdir do |root|
      server = TCPServer.new('127.0.0.1', 0)
      origin = Thread.new do
        Timeout.timeout(5) do
          sockets = [server.accept, server.accept]
          sockets.each do |socket|
            request = socket.gets
            loop do
              line = socket.gets
              break if line.nil? || line == "\r\n"
            end
            filename = request.include?('/two ') ? 'page2.html' : 'page1.html'
            html = File.binread(File.join(__dir__, 'fixtures', filename))
            socket.write("HTTP/1.1 200 OK\r\nContent-Length: #{html.bytesize}\r\nConnection: close\r\n\r\n")
            socket.write(html)
          end
        ensure
          sockets&.each(&:close)
        end
      end
      base = "http://127.0.0.1:#{server.addr[1]}"
      @settings['source']['urls'] = ["#{base}/one", "#{base}/two"]
      config = Configurator.new(@settings, root: root)
      assert_equal [6, 4, 4], Engine.new(config).run.values_at(:fetched, :selected, :stored)
      assert_includes File.read(config.log_path), 'worker=1'
      assert_includes File.read(config.log_path), 'worker=2'
      origin.value
    ensure
      origin&.kill if origin&.alive?
      server&.close
    end
  end

  private

  def parser(config) = SimpleWebsiteParser.new(config, fetcher: method(:fixture))

  def fixture(url)
    filename = url.end_with?('page_num=2') ? 'page2.html' : 'page1.html'
    File.read(File.join(__dir__, 'fixtures', filename), encoding: 'UTF-8')
  end
end
