# frozen_string_literal: true

require_relative '../lib/pipeline_dsl'

module HockeyCollector
  SEASONS_PIPELINE = Pipeline.pipeline('NHL | Standout seasons') do |seasons|
    seasons.source 'https://www.scrapethissite.com/pages/forms/',
                   'https://www.scrapethissite.com/pages/forms/?page_num=2',
                   card: 'tr.team'
    seasons.extract do |fields|
      fields.field :team, selector: 'td.name', type: :text
      fields.field :season, selector: 'td.year', type: :year
      fields.field :wins, selector: 'td.wins', type: :count
      fields.field :win_rate, selector: 'td.pct', type: :ratio
      fields.field :goal_diff, selector: 'td.diff', type: :integer
    end

    seasons.filter(:win_rate) { |rate| rate >= 550 }
    seasons.filter(:goal_diff) { |difference| difference >= 30 }
    seasons.save_to :sqlite, path: 'data/standout_seasons.sqlite3', table: 'team_seasons'
    seasons.export :json, path: 'output/standout_seasons.json'
    seasons.export :csv, path: 'output/standout_seasons.csv'
    seasons.export :yaml, path: 'output/standout_seasons.yml'
  end
end
