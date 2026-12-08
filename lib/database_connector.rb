# frozen_string_literal: true

require 'sqlite3'
require 'fileutils'

module HockeyCollector
  class DatabaseConnector
    Error = Class.new(StandardError)

    def initialize(config)
      FileUtils.mkdir_p(File.dirname(config.database))
      @db = SQLite3::Database.new(config.database)
      @db.busy_timeout(5_000)
      @table = config.table
      @db.execute(<<~SQL)
        CREATE TABLE IF NOT EXISTS "#{@table}" (
          team TEXT NOT NULL,
          season INTEGER NOT NULL CHECK(season BETWEEN 1900 AND 2100),
          wins INTEGER NOT NULL CHECK(wins >= 0),
          win_rate INTEGER NOT NULL CHECK(win_rate BETWEEN 0 AND 1000),
          goal_diff INTEGER NOT NULL,
          source_url TEXT NOT NULL,
          fetched_at TEXT NOT NULL,
          PRIMARY KEY(team, season)
        )
      SQL
    rescue SQLite3::Exception, SystemCallError => e
      @db&.close
      raise Error, "Cannot open SQLite: #{e.message}"
    end

    def save(items)
      sql = <<~SQL
        INSERT INTO "#{@table}" (team, season, wins, win_rate, goal_diff, source_url, fetched_at)
        VALUES (?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(team, season) DO UPDATE SET wins = excluded.wins, win_rate = excluded.win_rate,
          goal_diff = excluded.goal_diff, source_url = excluded.source_url, fetched_at = excluded.fetched_at
        WHERE excluded.fetched_at >= "#{@table}".fetched_at
      SQL
      @db.transaction do
        items.each { |item| @db.execute(sql, item.to_h.values) }
      end
    rescue SQLite3::Exception => e
      raise Error, "Cannot save team seasons: #{e.message}"
    end

    def all
      sql = "SELECT team, season, wins, win_rate, goal_diff, source_url, fetched_at FROM \"#{@table}\" " \
            'ORDER BY win_rate DESC, goal_diff DESC, team, season'
      ItemCollection.new(@db.execute(sql).map do |team, season, wins, rate, diff, url, timestamp|
        Item.new(team: team, season: season, wins: wins, win_rate: rate, goal_diff: diff,
                 source_url: url, fetched_at: timestamp)
      end)
    rescue SQLite3::Exception => e
      raise Error, "Cannot read SQLite: #{e.message}"
    end

    def close = @db.close
  end
end
