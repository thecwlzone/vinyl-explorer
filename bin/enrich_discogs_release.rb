
require "sqlite3"
require_relative "../lib/services/discogs_release_enricher"

discogs_release_id = ARGV[0]

unless discogs_release_id
  abort "Usage: ruby bin/enrich_discogs_release.rb DISCOGS_RELEASE_ID"
end

database = SQLite3::Database.new("db/vinyl.sqlite3")
database.results_as_hash = true

begin
  enricher = DiscogsReleaseEnricher.new(database)
  result = enricher.enrich(discogs_release_id.to_i)

  puts "Release enriched successfully:"
  puts "  Discogs ID:     #{result[:discogs_release_id]}"
  puts "  Title:          #{result[:title]}"
  puts "  Artists:        #{result[:artists].join(', ')}"
  puts "  Release credits: #{result[:release_credits]}"
  puts "  Track credits:   #{result[:track_credits]}"
ensure
  database.close
end
