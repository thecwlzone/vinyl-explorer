
require "csv"
require "digest"
require "sqlite3"

class DiscogsCsvImporter
  REQUIRED_HEADERS = %w[
    Artist
    Title
    Label
    Format
    Released
    release_id
    CollectionFolder
    Date\ Added
    Rating
    Collection\ Media\ Condition
    Collection\ Sleeve\ Condition
    Collection\ Notes
  ].freeze

  def initialize(database:, csv_path:)
    @database = database
    @csv_path = csv_path
  end

  def import
    imported = 0
    updated = 0
    skipped = 0

    rows = CSV.read(@csv_path, headers: true, encoding: "bom|utf-8")

    validate_headers!(rows.headers)

    @database.transaction do
      occurrences = Hash.new(0)

      rows.each_with_index do |row, index|
        release_id = integer_or_nil(row["release_id"])

        unless release_id
          skipped += 1
          next
        end

        date_added = row["Date Added"].to_s.strip

        if date_added.empty?
          raise ArgumentError,
                "CSV row #{index + 2} has a release ID but no Date Added value."
        end

        source_key = source_key_for(row, occurrences)

        release = find_or_create_release(row, release_id)
        associate_primary_artist(row, release["id"])

        existing = @database.get_first_value(
          "SELECT id FROM collection_items WHERE source_key = ?",
          source_key
        )

        if existing
          update_collection_item(existing, row, source_key, release["id"])
          updated += 1
        else
          insert_collection_item(row, source_key, release["id"])
          imported += 1
        end
      end
    end
    {
      imported: imported,
      updated: updated,
      skipped: skipped,
      total: imported + updated + skipped
    }
  end

  private

  def associate_primary_artist(row, release_id)
    artist_name = row["Artist"].to_s.strip

    return if artist_name.empty?

    artist = @database.get_first_row(
      "SELECT id FROM artists WHERE name = ?",
      artist_name
    )

    unless artist
      @database.execute(
        "INSERT INTO artists (name) VALUES (?)",
        artist_name
      )

      artist_id = @database.last_insert_row_id
    else
      artist_id = artist["id"]
    end

    @database.execute(
      <<~SQL,
        INSERT OR IGNORE INTO release_artists (
          release_id,
          artist_id,
          role
        )
        VALUES (?, ?, ?)
      SQL
      [ release_id, artist_id, "Primary artist" ]
    )
  end

  def validate_headers!(headers)
    missing = REQUIRED_HEADERS - headers

    return if missing.empty?

    raise ArgumentError, "CSV is missing required headers: #{missing.join(', ')}"
  end

  def integer_or_nil(value)
    return nil if value.nil? || value.strip.empty?

    Integer(value, 10)
  rescue ArgumentError
    nil
  end

  def source_key_for(row, _occurrences)
    identity = [
      row["release_id"].to_s.strip,
      row["Date Added"].to_s.strip
    ]

    Digest::SHA256.hexdigest(identity.join("\0"))
  end

  def find_or_create_release(row, discogs_release_id)
    existing = @database.get_first_row(
      "SELECT id FROM releases WHERE discogs_release_id = ?",
      discogs_release_id
    )

    return existing if existing

    @database.execute(
      <<~SQL,
        INSERT INTO releases (
          discogs_release_id,
          title,
          year,
          label,
          catalog_number,
          format
        )
        VALUES (?, ?, ?, ?, ?, ?)
      SQL
      [
        discogs_release_id,
        row["Title"],
        integer_or_nil(row["Released"]),
        row["Label"],
        row["Catalog#"],
        row["Format"]
      ]
    )

    { "id" => @database.last_insert_row_id }
  end

  def insert_collection_item(row, source_key, release_id)
    @database.execute(
      <<~SQL,
        INSERT INTO collection_items (
          release_id,
          source_key,
          collection_folder,
          date_added,
          rating,
          media_condition,
          sleeve_condition,
          notes
        )
        VALUES (?, ?, ?, ?, ?, ?, ?, ?)
      SQL
      collection_values(row, source_key, release_id)
    )
  end

  def update_collection_item(item_id, row, source_key, release_id)
    @database.execute(
      <<~SQL,
        UPDATE collection_items
        SET release_id = ?,
            source_key = ?,
            collection_folder = ?,
            date_added = ?,
            rating = ?,
            media_condition = ?,
            sleeve_condition = ?,
            notes = ?
        WHERE id = ?
      SQL
      collection_values(row, source_key, release_id) + [ item_id ]
    )
  end

  def collection_values(row, source_key, release_id)
    [
      release_id,
      source_key,
      row["CollectionFolder"],
      row["Date Added"],
      integer_or_nil(row["Rating"]),
      row["Collection Media Condition"],
      row["Collection Sleeve Condition"],
      row["Collection Notes"]
    ]
  end
end
