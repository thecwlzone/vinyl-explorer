
require "bundler/setup"
require "sqlite3"
require_relative "../lib/services/collection_search"

database_path = File.expand_path("../db/vinyl.sqlite3", __dir__)

database = SQLite3::Database.new(database_path)
database.results_as_hash = true

begin
  search = CollectionSearch.new(database)

  puts "\n=== General Search: Lee ==="

  search.search("Lee").each do |record|
    puts "#{record["artists"]} — #{record["title"]} (#{record["year"]})"
  end

  puts "\n=== Artist Search: Suzi ==="

  search.search_artist("Suzi").each do |record|
    puts "#{record["artists"]} — #{record["title"]} (#{record["year"]})"
  end

  puts "\n=== General Search: Bangla ==="

  search.search("Bangla").each do |record|
    puts "#{record["artists"]} — #{record["title"]} (#{record["year"]})"
  end
ensure
  database.close
end
