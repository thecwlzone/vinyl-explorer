require "sqlite3"
require_relative "../lib/services/discogs_release_enricher"

dry_run = ARGV.include?("--dry-run")

database = SQLite3::Database.new("db/vinyl.sqlite3")
database.results_as_hash = true

begin
  releases = database.execute(
    <<~SQL
      SELECT
        r.id,
        r.discogs_release_id,
        r.title
      FROM releases r
      LEFT JOIN release_enrichment_status s
        ON s.release_id = r.id
      WHERE r.discogs_release_id IS NOT NULL
        AND (s.status IS NULL OR s.status != 'success')
      ORDER BY r.id
    SQL
  )

  puts "Releases awaiting enrichment: #{releases.length}"

  if dry_run
    releases.each do |release|
      puts "#{release["discogs_release_id"]} - #{release["title"]}"
    end

    puts "Dry run complete. No API requests made."
    exit
  end

  enricher = DiscogsReleaseEnricher.new(database)

  successful = 0
  failed = 0

  releases.each_with_index do |release, index|
    discogs_id = release["discogs_release_id"]

    puts "\n[#{index + 1}/#{releases.length}] Enriching #{release["title"]} (#{discogs_id})"

    begin
      result = enricher.enrich(discogs_id)

      successful += 1

      puts "  Success: #{result[:release_credits]} release credits, " \
           "#{result[:track_credits]} track credits"
    rescue StandardError => e
      failed += 1
      puts "  FAILED: #{e.message}"
    end

    sleep 1.1 if index < releases.length - 1
  end

  puts "\nBatch enrichment complete."
  puts "  Successful: #{successful}"
  puts "  Failed:     #{failed}"

ensure
  database.close
end
