# frozen_string_literal: true

module HockeyCollector
  class Item
    attr_reader :team, :season, :wins, :win_rate, :goal_diff, :source_url, :fetched_at

    def initialize(team:, season:, wins:, win_rate:, goal_diff:, source_url:, fetched_at:)
      @team = team.to_s.strip.freeze
      raise ArgumentError, 'Missing team name or source URL' if @team.empty? || source_url.to_s.empty?
      raise ArgumentError, 'Invalid season' unless season.is_a?(Integer) && (1900..2100).cover?(season)
      raise ArgumentError, 'Invalid win count' unless wins.is_a?(Integer) && wins >= 0
      raise ArgumentError, 'Invalid win rate' unless win_rate.is_a?(Integer) && (0..1000).cover?(win_rate)
      raise ArgumentError, 'Invalid goal differential' unless goal_diff.is_a?(Integer)

      @season, @wins, @win_rate, @goal_diff = season, wins, win_rate, goal_diff
      @source_url, @fetched_at = source_url.to_s.dup.freeze, fetched_at.to_s.dup.freeze
      freeze
    end

    def key = [team, season]

    def to_h
      { team: team, season: season, wins: wins, win_rate: win_rate, goal_diff: goal_diff,
        source_url: source_url, fetched_at: fetched_at }
    end

    def inspect = "#<#{self.class} #{team.inspect} season=#{season} win_rate=#{win_rate}>"
  end

  class ItemCollection
    include Enumerable

    def initialize(items = [])
      @items = {}
      items.each { |item| add(item) }
    end

    def add(item)
      raise ArgumentError, 'Collection accepts Item objects' unless item.is_a?(Item)

      @items[item.key] = item
      self
    end

    def each(&block) = @items.each_value(&block)
    def size = @items.size
    def empty? = @items.empty?
    def records = map(&:to_h)
  end
end
