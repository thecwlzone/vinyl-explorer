
require "bundler/setup"
require "sqlite3"
require_relative "../lib/importers/discogs_csv_importer"

database_path = File.expand_path("../db/vinyl.sqlite3", __dir__)
csv_path = File.expand_path("../data/imports/discogs_collection.csv", __dir__)

unless File.exist?(csv_path)
  abort "CSV file not found: #{csv_path}"
end

database = SQLite3::Database.new(database_path)
database.results_as_hash = true

begin
  importer = DiscogsCsvImporter.new(
    database: database,
    csv_path: csv_path
  )

  result = importer.import

  puts "Discogs CSV import completed."
  puts "Imported: #{result[:imported]}"
  puts "Updated:  #{result[:updated]}"
  puts "Skipped:  #{result[:skipped]}"
  puts "Total:    #{result[:total]}"
ensure
  database.close
end
