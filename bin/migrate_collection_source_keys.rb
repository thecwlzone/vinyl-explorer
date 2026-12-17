
require "bundler/setup"
require "sqlite3"
require "digest"

project_root = File.expand_path("..", __dir__)
database_path = File.join(project_root, "db", "vinyl.sqlite3")

unless File.file?(database_path)
  abort "Database not found: #{database_path}"
end

database = SQLite3::Database.new(database_path)
database.results_as_hash = true

begin
  entries = database.execute(
    <<~SQL
      SELECT
        ci.id,
        r.discogs_release_id,
        ci.date_added
      FROM collection_items ci
      JOIN releases r ON r.id = ci.release_id
      ORDER BY ci.id
    SQL
  )

  abort "Migration refused: no collection entries found." if entries.empty?

  invalid_entries = entries.select do |entry|
    entry["discogs_release_id"].nil? ||
      entry["date_added"].to_s.strip.empty?
  end

  unless invalid_entries.empty?
    abort "Migration refused: #{invalid_entries.length} entries lack identity data."
  end

  proposed_keys = entries.map do |entry|
    identity = [
      entry["discogs_release_id"].to_s,
      entry["date_added"].to_s.strip
    ]

    Digest::SHA256.hexdigest(identity.join("\0"))
  end

  if proposed_keys.uniq.length != proposed_keys.length
    abort "Migration refused: duplicate proposed source keys detected."
  end

  database.transaction do
    entries.each_with_index do |entry, index|
      database.execute(
        "UPDATE collection_items SET source_key = ? WHERE id = ?",
        [proposed_keys[index], entry["id"]]
      )
    end
  end

  final_count = database.get_first_value(
    "SELECT COUNT(*) FROM collection_items"
  )

  keyed_count = database.get_first_value(
    "SELECT COUNT(*) FROM collection_items WHERE source_key IS NOT NULL"
  )

  unless final_count == entries.length && keyed_count == entries.length
    abort "Migration verification failed."
  end

  puts "Collection source-key migration completed."
  puts "Entries migrated: #{entries.length}"
  puts "Entries verified: #{keyed_count}"
ensure
  database.close
end

