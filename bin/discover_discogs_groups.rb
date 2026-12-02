
require "sqlite3"
require_relative "../lib/services/discogs_group_discovery"

database = SQLite3::Database.new("db/vinyl.sqlite3")
database.results_as_hash = true

begin
  discovery = DiscogsGroupDiscovery.new(database)
  results = discovery.discover

  puts "Discogs group discovery completed:"
  puts "  Releases checked:       #{results[:releases_checked]}"
  puts "  New artist profiles:    #{results[:artist_profiles_checked]}"
  puts "  Group matches found:    #{results[:groups_found]}"
  puts "  Groups newly enriched:  #{results[:groups_enriched]}"
  puts "  Errors:                 #{results[:errors].length}"

  unless results[:errors].empty?
    puts "\nErrors:"
    results[:errors].each do |error|
      puts "  Release #{error[:release_id]}: #{error[:message]}"
    end
  end
ensure
  database.close
end
