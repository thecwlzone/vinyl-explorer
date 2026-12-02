
require "sqlite3"
require_relative "../lib/services/discogs_release_enricher"

RSpec.describe DiscogsReleaseEnricher do
  before do
    @database = SQLite3::Database.new(":memory:")
    @database.results_as_hash = true
    @database.execute("PRAGMA foreign_keys = ON")

    @database.execute_batch(<<~SQL)
      CREATE TABLE releases (
        id INTEGER PRIMARY KEY,
        discogs_release_id INTEGER,
        title TEXT,
        year INTEGER,
        label TEXT,
        catalog_number TEXT,
        format TEXT,
        country TEXT,
        genres TEXT,
        styles TEXT,
        updated_at TEXT
      );

      CREATE TABLE artists (
        id INTEGER PRIMARY KEY,
        discogs_artist_id INTEGER UNIQUE,
        name TEXT NOT NULL
      );

      CREATE TABLE release_artists (
        release_id INTEGER NOT NULL REFERENCES releases(id),
        artist_id INTEGER NOT NULL REFERENCES artists(id),
        role TEXT NOT NULL DEFAULT '',
        PRIMARY KEY (release_id, artist_id, role)
      );

            CREATE TABLE groups (
        id INTEGER PRIMARY KEY,
        discogs_artist_id INTEGER UNIQUE,
        name TEXT NOT NULL
      );

      CREATE TABLE release_groups (
        release_id INTEGER NOT NULL REFERENCES releases(id),
        group_id INTEGER NOT NULL REFERENCES groups(id),
        role TEXT NOT NULL DEFAULT '',
        PRIMARY KEY (release_id, group_id, role)
      );

      CREATE TABLE credits (
        id INTEGER PRIMARY KEY,
        release_id INTEGER NOT NULL REFERENCES releases(id),
        artist_id INTEGER REFERENCES artists(id),
        credited_name TEXT,
        role TEXT,
        description TEXT,
        track_position TEXT
      );

      CREATE TABLE release_enrichment_status (
        release_id INTEGER PRIMARY KEY REFERENCES releases(id),
        status TEXT NOT NULL CHECK (status IN ('success', 'failed')),
        enriched_at TEXT,
        error_message TEXT,
        updated_at TEXT NOT NULL
      );
    SQL

    @database.execute(
      <<~SQL,
        INSERT INTO releases (
          id, discogs_release_id, title, year, label,
          catalog_number, format, country, genres, styles
        )
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      SQL
      [
        1, 1001, "Original Title", 1970, "Original Label",
        "OLD-001", "LP", "UK", "Rock", "Classic Rock"
      ]
    )

    @enricher = described_class.new(@database, token: "test-token")

    @release_profile = {
      "id" => 1001,
      "title" => "Updated Album",
      "year" => 1972,
      "country" => "US",
      "labels" => [
        { "name" => "Example Records", "catno" => "EX-123" }
      ],
      "formats" => [
        { "name" => "Vinyl", "descriptions" => [ "LP", "Album" ] }
      ],
      "genres" => [ "Rock", "Blues" ],
      "styles" => [ "Blues Rock" ],
      "artists" => [
        { "id" => 501, "name" => "Example Artist" }
      ],
      "extraartists" => [],
      "tracklist" => []
    }

    allow(@enricher).to receive(:fetch_release)
      .with(1001)
      .and_return(@release_profile)
  end

  after do
    @database.close
  end

  def release
    @database.get_first_row(
      "SELECT * FROM releases WHERE discogs_release_id = 1001"
    )
  end

  def add_credit(credited_name, role)
    @database.execute(
      <<~SQL,
        INSERT INTO credits (release_id, credited_name, role)
        VALUES (?, ?, ?)
      SQL
      [ 1, credited_name, role ]
    )
  end

  describe "#enrich" do
    it "updates release metadata" do
      @enricher.enrich(1001)

      updated = release

      expect(updated["title"]).to eq("Updated Album")
      expect(updated["year"]).to eq(1972)
      expect(updated["label"]).to eq("Example Records")
      expect(updated["catalog_number"]).to eq("EX-123")
      expect(updated["format"]).to eq("Vinyl, LP, Album")
      expect(updated["country"]).to eq("US")
      expect(updated["genres"]).to eq("Rock, Blues")
      expect(updated["styles"]).to eq("Blues Rock")
      expect(updated["updated_at"]).not_to be_nil
    end

    it "returns a summary of the enrichment" do
      result = @enricher.enrich(1001)

      expect(result).to include(
        discogs_release_id: 1001,
        title: "Updated Album",
        artists: [ "Example Artist" ],
        release_credits: 0,
        track_credits: 0
      )
    end

    it "creates primary artist associations" do
      @enricher.enrich(1001)

      artist = @database.get_first_row(
        "SELECT * FROM artists WHERE discogs_artist_id = 501"
      )

      expect(artist["name"]).to eq("Example Artist")

      association = @database.get_first_row(
        "SELECT * FROM release_artists WHERE release_id = 1"
      )

      expect(association["artist_id"]).to eq(artist["id"])
      expect(association["role"]).to eq("Primary artist")
    end


    it "associates an existing group instead of creating an artist" do
      @database.execute(
        "INSERT INTO groups (id, discogs_artist_id, name) VALUES (?, ?, ?)",
        [ 1, 501, "Example Artist" ]
      )

      @enricher.enrich(1001)

      group_association = @database.get_first_row(
        "SELECT * FROM release_groups WHERE release_id = 1"
      )

      expect(group_association["group_id"]).to eq(1)
      expect(group_association["role"]).to eq("Primary artist")

      artist = @database.get_first_row(
        "SELECT * FROM artists WHERE discogs_artist_id = 501"
      )

      expect(artist).to be_nil

      artist_association = @database.get_first_row(
        "SELECT * FROM release_artists WHERE release_id = 1"
      )

      expect(artist_association).to be_nil
    end


    it "imports release-level credits" do
      @release_profile["extraartists"] = [
        {
          "id" => 502,
          "name" => "Guest Musician",
          "anv" => "Guest",
          "role" => "Guitar",
          "tracks" => "A1, B1"
        }
      ]

      result = @enricher.enrich(1001)

      expect(result[:release_credits]).to eq(1)

      credit = @database.get_first_row(
        "SELECT * FROM credits WHERE release_id = 1"
      )

      expect(credit["credited_name"]).to eq("Guest")
      expect(credit["role"]).to eq("Guitar")
      expect(credit["description"]).to eq("A1, B1")
      expect(credit["track_position"]).to be_nil
    end

    it "imports track artists and additional track credits" do
      @release_profile["tracklist"] = [
        {
          "position" => "A1",
          "artists" => [
            { "id" => 503, "name" => "Track Artist", "role" => "" }
          ],
          "extraartists" => [
            {
              "id" => 504,
              "name" => "Session Musician",
              "role" => "Bass"
            }
          ]
        }
      ]

      result = @enricher.enrich(1001)

      expect(result[:track_credits]).to eq(2)

      credits = @database.execute(
        "SELECT * FROM credits WHERE release_id = 1 ORDER BY role"
      )

      expect(credits.map { |credit| credit["credited_name"] })
        .to contain_exactly("Track Artist", "Session Musician")

      expect(credits.map { |credit| credit["role"] })
        .to contain_exactly("Track artist", "Bass")

      expect(credits.map { |credit| credit["track_position"] })
        .to contain_exactly("A1", "A1")
    end

    it "imports credits from nested subtracks" do
      @release_profile["tracklist"] = [
        {
          "position" => "A1",
          "artists" => [],
          "extraartists" => [],
          "sub_tracks" => [
            {
              "position" => "A1.1",
              "artists" => [
                { "id" => 505, "name" => "Subtrack Artist" }
              ],
              "extraartists" => []
            }
          ]
        }
      ]

      result = @enricher.enrich(1001)

      expect(result[:track_credits]).to eq(1)

      credit = @database.get_first_row(
        "SELECT * FROM credits WHERE release_id = 1"
      )

      expect(credit["credited_name"]).to eq("Subtrack Artist")
      expect(credit["role"]).to eq("Track artist")
      expect(credit["track_position"]).to eq("A1.1")
    end

    it "reuses an existing artist and updates its Discogs ID" do
      @database.execute(
        "INSERT INTO artists (name) VALUES (?)",
        [ "Example Artist" ]
      )

      original_id = @database.last_insert_row_id

      @enricher.enrich(1001)

      artist = @database.get_first_row(
        "SELECT * FROM artists WHERE name = ?",
        [ "Example Artist" ]
      )

      expect(artist["id"]).to eq(original_id)
      expect(artist["discogs_artist_id"]).to eq(501)

      expect(
        @database.get_first_value("SELECT COUNT(*) FROM artists")
      ).to eq(1)
    end

    it "replaces previous credits when enrichment is repeated" do
      @release_profile["extraartists"] = [
        {
          "id" => 502,
          "name" => "First Musician",
          "role" => "Guitar"
        }
      ]

      @enricher.enrich(1001)

      expect(
        @database.get_first_value("SELECT COUNT(*) FROM credits")
      ).to eq(1)

      @release_profile["extraartists"] = [
        {
          "id" => 503,
          "name" => "Second Musician",
          "role" => "Bass"
        }
      ]

      @enricher.enrich(1001)

      credits = @database.execute(
        "SELECT credited_name, role FROM credits WHERE release_id = 1"
      )

      expect(credits.length).to eq(1)
      expect(credits.first["credited_name"]).to eq("Second Musician")
      expect(credits.first["role"]).to eq("Bass")
    end

    it "rejects a release that is not in the local database" do
      allow(@enricher).to receive(:fetch_release)
        .with(9999)
        .and_return(@release_profile)

      expect {
        @enricher.enrich(9999)
      }.to raise_error(
        RuntimeError,
        "Local release not found: 9999"
      )
    end

    it "rolls back metadata updates when credit insertion fails" do
      @release_profile["extraartists"] = [
        {
          "id" => 502,
          "name" => "Guest Musician",
          "role" => "Guitar"
        }
      ]

      @database.execute_batch(<<~SQL)
        CREATE TRIGGER reject_credit_insert
        BEFORE INSERT ON credits
        BEGIN
          SELECT RAISE(ABORT, 'Simulated credit insertion failure');
        END;
      SQL

      expect {
        @enricher.enrich(1001)
      }.to raise_error(
        SQLite3::ConstraintException,
        /Simulated credit insertion failure/
      )

      expect(release["title"]).to eq("Original Title")
      expect(release["year"]).to eq(1970)

      expect(
        @database.get_first_value("SELECT COUNT(*) FROM artists")
      ).to eq(0)

      expect(
        @database.get_first_value("SELECT COUNT(*) FROM release_artists")
      ).to eq(0)
    end

    it "does not modify the database when the API request fails" do
      allow(@enricher).to receive(:fetch_release)
        .with(1001)
        .and_raise("Discogs API error: HTTP 404")

      expect {
        @enricher.enrich(1001)
        status = @database.get_first_row(
          "SELECT * FROM release_enrichment_status WHERE release_id = 1"
        )

        expect(status["status"]).to eq("success")
        expect(status["enriched_at"]).not_to be_nil
        expect(status["error_message"]).to be_nil
      }.to raise_error(/Discogs API error: HTTP 404/)

      expect(release["title"]).to eq("Original Title")
      expect(release["year"]).to eq(1970)
      status = @database.get_first_row(
       "SELECT * FROM release_enrichment_status WHERE release_id = 1"
      )

      expect(status["status"]).to eq("failed")
      expect(status["error_message"]).to eq("Discogs API error: HTTP 404")
      expect(status["enriched_at"]).to be_nil
    end
  end
end
