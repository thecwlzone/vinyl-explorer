
require "csv"
require "tempfile"
require "sqlite3"
require_relative "../lib/importers/discogs_csv_importer"

RSpec.describe DiscogsCsvImporter do
  HEADERS = [
    "Catalog#",
    "Artist",
    "Title",
    "Label",
    "Format",
    "Rating",
    "Released",
    "release_id",
    "CollectionFolder",
    "Date Added",
    "Collection Media Condition",
    "Collection Sleeve Condition",
    "Collection Notes"
  ].freeze

  before do
    @database = SQLite3::Database.new(":memory:")
    @database.results_as_hash = true

    @database.execute_batch(<<~SQL)
      CREATE TABLE releases (
        id INTEGER PRIMARY KEY,
        discogs_release_id INTEGER UNIQUE,
        title TEXT,
        year INTEGER,
        label TEXT,
        catalog_number TEXT,
        format TEXT
      );

      CREATE TABLE collection_items (
        id INTEGER PRIMARY KEY,
        release_id INTEGER NOT NULL REFERENCES releases(id),
        discogs_instance_id INTEGER UNIQUE,
        source_key TEXT UNIQUE,
        collection_folder TEXT,
        date_added TEXT,
        rating INTEGER,
        media_condition TEXT,
        sleeve_condition TEXT,
        notes TEXT
      );

      CREATE TABLE artists (
        id INTEGER PRIMARY KEY,
        name TEXT NOT NULL
      );

      CREATE TABLE release_artists (
        release_id INTEGER NOT NULL,
        artist_id INTEGER NOT NULL,
        role TEXT NOT NULL DEFAULT '',
        PRIMARY KEY (release_id, artist_id, role)
      );
    SQL

    @csv_file = Tempfile.new([ "discogs_collection", ".csv" ])
    @csv_path = @csv_file.path
  end

  after do
    @database.close
    @csv_file.close!
  end

  def write_csv(rows, headers = HEADERS)
    CSV.open(@csv_path, "w") do |csv|
      csv << headers
      rows.each { |row| csv << row }
    end
  end

  def collection_row(overrides = {})
    values = {
      "Catalog#" => "SP-4199",
      "Artist" => "Lee Michaels",
      "Title" => "Lee Michaels",
      "Label" => "A&M Records",
      "Format" => "LP, Album",
      "Rating" => "",
      "Released" => "1969",
      "release_id" => "14993536",
      "CollectionFolder" => "Rock",
      "Date Added" => "2026-11-28 14:22:21",
      "Collection Media Condition" => "",
      "Collection Sleeve Condition" => "Good (G)",
      "Collection Notes" => ""
    }

    values.merge(overrides).values_at(*HEADERS)
  end

  def run_import
    described_class.new(
      database: @database,
      csv_path: @csv_path
    ).import
  end

  describe "#import" do
    it "imports a new collection entry" do
      write_csv([ collection_row ])

      result = run_import

      expect(result).to eq(
        imported: 1,
        updated: 0,
        skipped: 0,
        total: 1
      )

      expect(@database.get_first_value(
        "SELECT COUNT(*) FROM collection_items"
      )).to eq(1)

      expect(@database.get_first_value(
        "SELECT COUNT(*) FROM releases"
      )).to eq(1)

      expect(@database.get_first_value(
        "SELECT COUNT(*) FROM artists"
      )).to eq(1)
    end

    it "does not duplicate entries when the same CSV is imported twice" do
      write_csv([ collection_row ])

      first_result = run_import
      second_result = run_import

      expect(first_result[:imported]).to eq(1)
      expect(second_result[:imported]).to eq(0)
      expect(second_result[:updated]).to eq(1)

      expect(@database.get_first_value(
        "SELECT COUNT(*) FROM collection_items"
      )).to eq(1)
    end

    it "updates collection metadata without creating a duplicate entry" do
      write_csv([ collection_row ])
      run_import

      updated_row = collection_row(
        "Rating" => "5",
        "Collection Sleeve Condition" => "Very Good (VG)",
        "Collection Notes" => "Clean copy"
      )

      write_csv([ updated_row ])
      result = run_import

      expect(result[:imported]).to eq(0)
      expect(result[:updated]).to eq(1)

      expect(@database.get_first_value(
        "SELECT COUNT(*) FROM collection_items"
      )).to eq(1)

      item = @database.get_first_row(
        "SELECT rating, sleeve_condition, notes FROM collection_items"
      )

      expect(item["rating"]).to eq(5)
      expect(item["sleeve_condition"]).to eq("Very Good (VG)")
      expect(item["notes"]).to eq("Clean copy")
    end

    it "skips rows with invalid Discogs release IDs" do
      write_csv([
        collection_row("release_id" => ""),
        collection_row("release_id" => "not-a-number")
      ])

      result = run_import

      expect(result[:imported]).to eq(0)
      expect(result[:skipped]).to eq(2)

      expect(@database.get_first_value(
        "SELECT COUNT(*) FROM collection_items"
      )).to eq(0)
    end

    it "rejects CSV files with missing required headers" do
      write_csv(
        [ collection_row ],
        HEADERS - [ "Collection Notes" ]
      )

      expect {
        run_import
      }.to raise_error(
        ArgumentError,
        /CSV is missing required headers/
      )

      expect(@database.get_first_value(
        "SELECT COUNT(*) FROM collection_items"
      )).to eq(0)
    end

    it "imports separate copies of the same release added on different dates" do
      first_copy = collection_row(
        "Date Added" => "2026-11-28 14:22:21"
      )

      second_copy = collection_row(
        "Date Added" => "2026-12-01 10:15:00"
      )

      write_csv([ first_copy, second_copy ])

      result = run_import

      expect(result[:imported]).to eq(2)
      expect(result[:updated]).to eq(0)

      expect(@database.get_first_value(
        "SELECT COUNT(*) FROM collection_items"
      )).to eq(2)

      expect(@database.get_first_value(
        "SELECT COUNT(*) FROM releases"
      )).to eq(1)
    end

    it "rejects rows with a valid release ID but missing Date Added" do
      valid_row = collection_row

      missing_date_row = collection_row(
        "release_id" => "14993537",
        "Date Added" => ""
      )

      write_csv([ valid_row, missing_date_row ])

      expect {
        run_import
      }.to raise_error(
        ArgumentError,
        /CSV row 3 has a release ID but no Date Added value/
      )

      expect(@database.get_first_value(
        "SELECT COUNT(*) FROM collection_items"
      )).to eq(0)

      expect(@database.get_first_value(
        "SELECT COUNT(*) FROM releases"
      )).to eq(0)

      expect(@database.get_first_value(
        "SELECT COUNT(*) FROM artists"
      )).to eq(0)
    end

    it "rolls back all changes when an import fails" do
      valid_row = collection_row

      write_csv([ valid_row ])

      allow(@database).to receive(:execute).and_wrap_original do |original, *args|
        if args.first.to_s.include?("INSERT INTO collection_items")
          raise SQLite3::ConstraintException, "Simulated database failure"
        end

        original.call(*args)
      end

      expect {
        run_import
      }.to raise_error(SQLite3::ConstraintException)

      expect(@database.get_first_value(
        "SELECT COUNT(*) FROM collection_items"
      )).to eq(0)

      expect(@database.get_first_value(
        "SELECT COUNT(*) FROM releases"
      )).to eq(0)

      expect(@database.get_first_value(
        "SELECT COUNT(*) FROM artists"
      )).to eq(0)
    end
  end
end
