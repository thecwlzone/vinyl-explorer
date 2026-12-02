
require "sqlite3"
require "json"
require_relative "../lib/services/discogs_group_discovery"

RSpec.describe DiscogsGroupDiscovery do
  before do
    @database = SQLite3::Database.new(":memory:")
    @database.results_as_hash = true

    @database.execute_batch(<<~SQL)
      CREATE TABLE releases (
        id INTEGER PRIMARY KEY,
        discogs_release_id INTEGER
      );

      CREATE TABLE collection_items (
        id INTEGER PRIMARY KEY,
        release_id INTEGER
      );

      CREATE TABLE groups (
        id INTEGER PRIMARY KEY,
        discogs_artist_id INTEGER,
        name TEXT
      );

      CREATE TABLE discogs_release_profiles (
        discogs_release_id INTEGER PRIMARY KEY,
        artists_json TEXT NOT NULL,
        checked_at TEXT NOT NULL
      );

      CREATE TABLE discogs_artist_profiles (
        discogs_artist_id INTEGER PRIMARY KEY,
        name TEXT NOT NULL,
        is_group INTEGER NOT NULL,
        members_json TEXT NOT NULL DEFAULT '[]',
        checked_at TEXT NOT NULL
      );
    SQL

    @enricher = double("DiscogsGroupEnricher")
    allow(@enricher).to receive(:enrich)

    allow(DiscogsGroupEnricher).to receive(:new)
      .with(@database, token: "test-token")
      .and_return(@enricher)

    @discovery = described_class.new(@database, token: "test-token")
  end

  after do
    @database.close
  end

  def add_release(release_id)
    @database.execute(
      "INSERT INTO releases (id, discogs_release_id) VALUES (?, ?)",
      [ release_id, release_id + 1000 ]
    )

    @database.execute(
      "INSERT INTO collection_items (release_id) VALUES (?)",
      [ release_id ]
    )
  end

  describe "#discover" do
    it "discovers and enriches a group" do
      add_release(1)

      allow(@discovery).to receive(:fetch_resource)
        .with("releases", 1001)
        .and_return(
          "artists" => [
            { "id" => 500, "name" => "Example Band" }
          ]
        )

      allow(@discovery).to receive(:fetch_resource)
        .with("artists", 500)
        .and_return(
          {
            "id" => 500,
            "name" => "Example Band",
            "members" => [
              { "id" => 501, "name" => "Member One" }
            ]
          }
        )

      results = @discovery.discover

      expect(results[:releases_checked]).to eq(1)
      expect(results[:artist_profiles_checked]).to eq(1)
      expect(results[:groups_found]).to eq(1)
      expect(results[:groups_enriched]).to eq(1)
      expect(results[:errors]).to be_empty

      expect(@enricher).to have_received(:enrich)
        .with(500, profile: hash_including("name" => "Example Band"))
    end

    it "enriches a group only once when it appears on multiple releases" do
      add_release(1)
      add_release(2)

      allow(@discovery).to receive(:fetch_resource) do |resource, id|
        case [ resource, id ]
        when [ "releases", 1001 ], [ "releases", 1002 ]
          {
            "artists" => [
              { "id" => 500, "name" => "Example Band" }
            ]
          }
        when [ "artists", 500 ]
          {
            "id" => 500,
            "name" => "Example Band",
            "members" => [
              { "id" => 501, "name" => "Member One" }
            ]
          }
        else
          raise "Unexpected API request: #{resource}/#{id}"
        end
      end

      results = @discovery.discover

      expect(results[:releases_checked]).to eq(2)
      expect(results[:groups_found]).to eq(1)
      expect(results[:groups_enriched]).to eq(1)

      expect(@enricher).to have_received(:enrich)
        .with(500, profile: anything).once
    end

    it "uses cached release and artist profiles on subsequent runs" do
      add_release(1)

      allow(@discovery).to receive(:fetch_resource)
        .with("releases", 1001)
        .and_return(
          "artists" => [
            { "id" => 500, "name" => "Example Band" }
          ]
        )

      allow(@discovery).to receive(:fetch_resource)
        .with("artists", 500)
        .and_return(
          {
            "id" => 500,
            "name" => "Example Band",
            "members" => [
              { "id" => 501, "name" => "Member One" }
            ]
          }
        )

      first_results = @discovery.discover

      expect(first_results[:artist_profiles_checked]).to eq(1)

      second_results = @discovery.discover

      expect(second_results[:artist_profiles_checked]).to eq(0)
      expect(second_results[:groups_found]).to eq(1)
      expect(second_results[:groups_enriched]).to eq(1)

      expect(@discovery).to have_received(:fetch_resource).twice
    end

    it "ignores Various and artists without group members" do
      add_release(1)

      allow(@discovery).to receive(:fetch_resource)
        .with("releases", 1001)
        .and_return(
          "artists" => [
            { "id" => 194, "name" => "Various" },
            { "id" => 600, "name" => "Solo Artist" }
          ]
        )

      allow(@discovery).to receive(:fetch_resource)
        .with("artists", 600)
        .and_return(
          {
            "id" => 600,
            "name" => "Solo Artist",
            "members" => []
          }
        )

      results = @discovery.discover

      expect(results[:groups_found]).to eq(0)
      expect(results[:groups_enriched]).to eq(0)
      expect(results[:errors]).to be_empty

      expect(@discovery).not_to have_received(:fetch_resource)
        .with("artists", 194)

      expect(@enricher).not_to have_received(:enrich)
    end

    it "does not enrich a group that is already in the database" do
      add_release(1)

      @database.execute(
        "INSERT INTO groups (discogs_artist_id, name) VALUES (?, ?)",
        [ 500, "Example Band" ]
      )

      allow(@discovery).to receive(:fetch_resource)
        .with("releases", 1001)
        .and_return(
          "artists" => [
            { "id" => 500, "name" => "Example Band" }
          ]
        )

      allow(@discovery).to receive(:fetch_resource)
        .with("artists", 500)
        .and_return(
          {
            "id" => 500,
            "name" => "Example Band",
            "members" => [
              { "id" => 501, "name" => "Member One" }
            ]
          }
        )

      results = @discovery.discover

      expect(results[:groups_found]).to eq(1)
      expect(results[:groups_enriched]).to eq(0)
      expect(@enricher).not_to have_received(:enrich)
    end

    it "continues processing other artists when an artist profile request fails" do
      add_release(1)

      allow(@discovery).to receive(:fetch_resource) do |resource, id|
        case [ resource, id ]
        when [ "releases", 1001 ]
          {
            "artists" => [
              { "id" => 700, "name" => "Unavailable Artist" },
              { "id" => 500, "name" => "Example Band" }
            ]
          }
        when [ "artists", 700 ]
          raise "HTTP 404"
        when [ "artists", 500 ]
          {
            "id" => 500,
            "name" => "Example Band",
            "members" => [
              { "id" => 501, "name" => "Member One" }
            ]
          }
        else
          raise "Unexpected API request: #{resource}/#{id}"
        end
      end

      results = @discovery.discover

      expect(results[:groups_found]).to eq(1)
      expect(results[:groups_enriched]).to eq(1)
      expect(results[:errors].length).to eq(1)
      expect(results[:errors].first[:message]).to include("Artist 700")
      expect(results[:errors].first[:message]).to include("HTTP 404")
    end
  end
end
