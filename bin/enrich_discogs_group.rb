
require "sqlite3"
require_relative "../lib/services/discogs_group_enricher"

discogs_artist_id = ARGV[0]
abort "Usage: ruby bin/enrich_discogs_group.rb DISCOGS_ARTIST_ID" unless discogs_artist_id

database = SQLite3::Database.new("db/vinyl.sqlite3")
database.results_as_hash = true

begin
  enricher = DiscogsGroupEnricher.new(database)
  result = enricher.enrich(discogs_artist_id.to_i)

  puts "Group enriched successfully:"
  puts "  Group:          #{result[:group]}"
  puts "  Discogs ID:     #{result[:discogs_artist_id]}"
  puts "  Members:        #{result[:members]}"
  puts "  Collection releases: #{result[:release_links]}"
ensure
  database.close
end
