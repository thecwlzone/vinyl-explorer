
require "json"
require "sqlite3"
require_relative "../lib/services/collection_search"

RSpec.describe CollectionSearch do
  before do
    @database = SQLite3::Database.new(":memory:")
    @database.results_as_hash = true

    @database.execute_batch(<<~SQL)
      CREATE TABLE releases (
        id INTEGER PRIMARY KEY,
        discogs_release_id INTEGER,
        title TEXT,
        year INTEGER,
        label TEXT,
        catalog_number TEXT,
        format TEXT
      );

      CREATE TABLE collection_items (
        id INTEGER PRIMARY KEY,
        release_id INTEGER
      );

      CREATE TABLE artists (
        id INTEGER PRIMARY KEY,
        name TEXT
      );

      CREATE TABLE release_artists (
        release_id INTEGER,
        artist_id INTEGER,
        role TEXT
      );

      CREATE TABLE groups (
        id INTEGER PRIMARY KEY,
        name TEXT
      );

      CREATE TABLE group_members (
        group_id INTEGER,
        artist_id INTEGER,
        membership_notes TEXT
      );

      CREATE TABLE release_groups (
        release_id INTEGER,
        group_id INTEGER,
        role TEXT
      );

      CREATE TABLE credits (
        id INTEGER PRIMARY KEY,
        release_id INTEGER,
        artist_id INTEGER,
        credited_name TEXT,
        role TEXT,
        description TEXT,
        track_position TEXT
      );
    SQL

    # Test releases
    @database.execute(
      "INSERT INTO releases VALUES (?, ?, ?, ?, ?, ?, ?)",
      [ 1, 1001, "Songs For A Tailor", 1969, "Polydor", "583 059", "LP" ]
    )

    @database.execute(
      "INSERT INTO releases VALUES (?, ?, ?, ?, ?, ?, ?)",
      [ 2, 1002, "Disraeli Gears", 1967, "Reaction", "593 003", "LP" ]
    )

    @database.execute(
      "INSERT INTO releases VALUES (?, ?, ?, ?, ?, ?, ?)",
      [ 3, 1003, "Your Mama Won't Like Me", 1975, "Arista", "AL 4035", "LP" ]
    )

    @database.execute(
      "INSERT INTO releases VALUES (?, ?, ?, ?, ?, ?, ?)",
      [ 4, 1004, "Test Album", 1980, "Atlantic", "ATL 100", "LP" ]
    )

    # Collection entries
    @database.execute(
      "INSERT INTO collection_items (release_id) VALUES (1), (2), (3), (4)"
    )

    # Artists
    @database.execute(
      "INSERT INTO artists VALUES (?, ?), (?, ?), (?, ?), (?, ?)",
      [
        1, "Jack Bruce",
        2, "Cream",
        3, "Suzi Quatro",
        4, "Other Artist"
      ]
    )

    # Direct artist credits
    @database.execute(
      "INSERT INTO release_artists VALUES (?, ?, ?), (?, ?, ?)",
      [
        1, 1, "Primary artist",
        3, 3, "Primary artist"
      ]
    )

    # Group membership
    @database.execute(
      "INSERT INTO groups VALUES (?, ?)",
      [ 1, "Cream" ]
    )

    @database.execute(
      "INSERT INTO group_members VALUES (?, ?, ?)",
      [ 1, 1, "Bass and vocals" ]
    )

    # Cream credited on Disraeli Gears
    @database.execute(
      "INSERT INTO release_groups VALUES (?, ?, ?)",
      [ 2, 1, "Primary artist" ]
    )

    # Jack Bruce credited as bassist on another artist's album
    @database.execute(
      <<~SQL,
        INSERT INTO credits (
          release_id,
          artist_id,
          credited_name,
          role
        )
        VALUES (?, ?, ?, ?)
      SQL
      [ 4, 1, "Jack Bruce", "Bass" ]
    )

    @search = CollectionSearch.new(@database)
  end

  after do
    @database.close
  end

  describe "#search" do
    it "finds releases by album title" do
      results = @search.search("Songs For A Tailor")

      expect(results.map { |record| record["title"] })
        .to include("Songs For A Tailor")
    end

    it "finds releases by artist name" do
      results = @search.search("Suzi Quatro")

      expect(results.map { |record| record["title"] })
        .to include("Your Mama Won't Like Me")
    end

    it "finds releases by label" do
      results = @search.search("Polydor")

      expect(results.map { |record| record["title"] })
        .to include("Songs For A Tailor")
    end

    it "finds releases by catalog number" do
      results = @search.search("AL 4035")

      expect(results.map { |record| record["title"] })
        .to include("Your Mama Won't Like Me")
    end

    it "returns no results for an empty query" do
      expect(@search.search("")).to eq([])
    end
  end

  describe "#search_artist" do
    it "finds releases credited to an artist" do
      results = @search.search_artist("Jack Bruce")

      expect(results.map { |record| record["title"] })
        .to include("Songs For A Tailor")
    end

    it "returns no results for an unknown artist" do
      expect(@search.search_artist("Unknown Artist")).to eq([])
    end

    it "returns no results for an empty artist name" do
      expect(@search.search_artist("")).to eq([])
    end
  end

  describe "#search_musician" do
    it "finds releases through direct artist credits" do
      results = @search.search_musician("Jack Bruce")

      match = results.find do |record|
        record["title"] == "Songs For A Tailor"
      end

      expect(match).not_to be_nil
      expect(match["match_details"]).to include("Direct artist: Jack Bruce")
    end

    it "finds releases through band membership" do
      results = @search.search_musician("Jack Bruce")

      match = results.find do |record|
        record["title"] == "Disraeli Gears"
      end

      expect(match).not_to be_nil
      expect(match["match_details"]).to include("Band membership: Cream")
    end

    it "finds releases through individual musician credits" do
      results = @search.search_musician("Jack Bruce")

      match = results.find do |record|
        record["title"] == "Test Album"
      end

      expect(match).not_to be_nil
      expect(match["match_details"])
        .to include("Individual credit: Jack Bruce (Bass)")
    end

    it "returns structured match details" do
      results = @search.search_musician("Jack Bruce")

      match = results.find do |record|
        record["title"] == "Test Album"
      end

      expect(match).not_to be_nil

      matches = JSON.parse(match["matches"])

      expect(matches).to include(
        hash_including(
          "match_type" => "Individual credit",
          "matched_name" => "Jack Bruce",
          "credit_role" => "Bass",
          "credit_level" => "Release-level"
        )
      )
    end

    it "returns no results for an empty search" do
      expect(@search.search_musician("")).to eq([])
    end
  end
end
