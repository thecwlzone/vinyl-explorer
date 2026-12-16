require "sqlite3"
require_relative "../lib/services/collection_browser"

RSpec.describe CollectionBrowser do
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
        format TEXT,
        country TEXT,
        genres TEXT,
        styles TEXT
      );

      CREATE TABLE collection_items (
        id INTEGER PRIMARY KEY,
        release_id INTEGER,
        collection_folder TEXT,
        date_added TEXT,
        rating INTEGER
      );

      CREATE TABLE artists (
        id INTEGER PRIMARY KEY,
        discogs_artist_id INTEGER,
        name TEXT NOT NULL
      );

      CREATE TABLE release_artists (
        release_id INTEGER,
        artist_id INTEGER,
        role TEXT
      );

      CREATE TABLE groups (
        id INTEGER PRIMARY KEY,
        discogs_artist_id INTEGER,
        name TEXT NOT NULL
      );

      CREATE TABLE release_groups (
        release_id INTEGER,
        group_id INTEGER,
        role TEXT NOT NULL DEFAULT ''
      );

      CREATE TABLE group_members (
        group_id INTEGER,
        artist_id INTEGER,
        membership_notes TEXT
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
  end

  after do
    @database.close
  end

  describe "#find_artist" do
    it "returns an artist by local ID" do
      @database.execute(
        "INSERT INTO artists (id, discogs_artist_id, name) VALUES (?, ?, ?)",
        [ 245, 106909, "Jack Bruce" ]
      )

      browser = CollectionBrowser.new(@database)
      artist = browser.find_artist(245)

      expect(artist["artist_id"]).to eq(245)
      expect(artist["discogs_artist_id"]).to eq(106909)
      expect(artist["name"]).to eq("Jack Bruce")
    end

    it "returns nil when the artist does not exist" do
      browser = CollectionBrowser.new(@database)

      expect(browser.find_artist(999)).to be_nil
    end
  end

  describe "#find_group" do
    it "returns a group by local ID" do
      @database.execute(
        "INSERT INTO groups (id, discogs_artist_id, name) VALUES (?, ?, ?)",
        [ 1, 12345, "West, Bruce & Laing" ]
      )

      browser = CollectionBrowser.new(@database)
      group = browser.find_group(1)

      expect(group["group_id"]).to eq(1)
      expect(group["discogs_artist_id"]).to eq(12345)
      expect(group["name"]).to eq("West, Bruce & Laing")
    end

    it "returns nil when the group does not exist" do
      browser = CollectionBrowser.new(@database)

      expect(browser.find_group(999)).to be_nil
    end
  end

    describe "#group_members" do
    it "returns the group's members and membership notes" do
      @database.execute(
        "INSERT INTO groups (id, name) VALUES (1, 'West, Bruce & Laing')"
      )

      @database.execute(
        "INSERT INTO artists (id, name) VALUES
          (245, 'Jack Bruce'),
          (246, 'Leslie West'),
          (247, 'Corky Laing')"
      )

      @database.execute(
        "INSERT INTO group_members (group_id, artist_id, membership_notes) VALUES
          (1, 245, 'Active member'),
          (1, 246, 'Active member'),
          (1, 247, 'Active member')"
      )

      browser = CollectionBrowser.new(@database)
      members = browser.group_members(1)

      expect(members.length).to eq(3)
      expect(members.map { |member| member["artist_name"] }).to contain_exactly(
        "Jack Bruce",
        "Leslie West",
        "Corky Laing"
      )
      expect(members.all? { |member| member["membership_notes"] == "Active member" }).to be true
    end
  end

  describe "#artist_groups" do
    it "returns the groups associated with an artist" do
      @database.execute(
        "INSERT INTO artists (id, name) VALUES (245, 'Jack Bruce')"
      )

      @database.execute(
        "INSERT INTO groups (id, name) VALUES (1, 'West, Bruce & Laing')"
      )

      @database.execute(
        "INSERT INTO group_members (group_id, artist_id, membership_notes) VALUES (1, 245, 'Active member')"
      )

      browser = CollectionBrowser.new(@database)
      groups = browser.artist_groups(245)

      expect(groups.length).to eq(1)
      expect(groups.first["group_name"]).to eq("West, Bruce & Laing")
      expect(groups.first["membership_notes"]).to eq("Active member")
    end
  end

  describe "#group_releases" do
    it "returns releases associated with a group" do
      @database.execute(
        "INSERT INTO groups (id, name) VALUES (1, 'West, Bruce & Laing')"
      )

      @database.execute(
        "INSERT INTO releases (id, title, year, label, catalog_number) VALUES
          (1, 'Why Dontcha', 1972, 'Columbia', 'KC 31929'),
          (2, 'Whatever Turns You On', 1973, 'Windfall Records', 'KC 32216')"
      )

      @database.execute(
        "INSERT INTO release_groups (release_id, group_id, role) VALUES
          (1, 1, 'Main'),
          (2, 1, 'Main')"
      )

      browser = CollectionBrowser.new(@database)
      releases = browser.group_releases(1)

      expect(releases.length).to eq(2)
      expect(releases.map { |release| release["title"] }).to contain_exactly(
        "Why Dontcha",
        "Whatever Turns You On"
      )
      expect(releases.all? { |release| release["role"] == "Main" }).to be true
    end

    it "returns no releases when the group has no associations" do
      browser = CollectionBrowser.new(@database)

      expect(browser.group_releases(999)).to be_empty
    end
  end

  describe "#release_entities" do
    before do
      @database.execute(
        "INSERT INTO artists (id, discogs_artist_id, name) VALUES
          (553, 780741, 'West, Bruce & Laing'),
          (245, 106909, 'Jack Bruce')"
      )

      @database.execute(
        "INSERT INTO groups (id, discogs_artist_id, name)
         VALUES (16, 780741, 'West, Bruce & Laing')"
      )

      @database.execute(
        "INSERT INTO releases (id, title) VALUES (60, 'Whatever Turns You On')"
      )
    end

    it "suppresses an artist when a group has the same Discogs ID" do
      @database.execute(
        "INSERT INTO release_artists (release_id, artist_id, role)
         VALUES (60, 553, 'Main')"
      )

      @database.execute(
        "INSERT INTO release_groups (release_id, group_id, role)
         VALUES (60, 16, 'Main')"
      )

      browser = CollectionBrowser.new(@database)
      entities = browser.release_entities(60)

      expect(entities.length).to eq(1)
      expect(entities.first["entity_type"]).to eq("group")
      expect(entities.first["entity_id"]).to eq(16)
      expect(entities.first["entity_name"]).to eq("West, Bruce & Laing")
    end

    it "retains artists that do not share a Discogs ID with a group" do
      @database.execute(
        "INSERT INTO release_artists (release_id, artist_id, role)
         VALUES (60, 245, 'Main')"
      )

      browser = CollectionBrowser.new(@database)
      entities = browser.release_entities(60)

      expect(entities.length).to eq(1)
      expect(entities.first["entity_type"]).to eq("artist")
      expect(entities.first["entity_id"]).to eq(245)
      expect(entities.first["entity_name"]).to eq("Jack Bruce")
    end
  end

  describe "#credits" do
    it "returns artist IDs for recognized credits" do
      @database.execute(
        "INSERT INTO artists (id, discogs_artist_id, name)
         VALUES (245, 106909, 'Jack Bruce')"
      )

      @database.execute(
        "INSERT INTO releases (id, title) VALUES (60, 'Whatever Turns You On')"
      )

      @database.execute(
        "INSERT INTO credits
         (release_id, artist_id, credited_name, role, track_position)
         VALUES (60, 245, 'Jack Bruce', 'Bass', 'A1')"
      )

      browser = CollectionBrowser.new(@database)
      credits = browser.credits(60)

      expect(credits.length).to eq(1)
      expect(credits.first["artist_id"]).to eq(245)
      expect(credits.first["credited_name"]).to eq("Jack Bruce")
      expect(credits.first["role"]).to eq("Bass")
      expect(credits.first["track_position"]).to eq("A1")
    end
  end

  describe "#artist_releases" do
    before do
      @database.execute(
        "INSERT INTO artists (id, name) VALUES (245, 'Jack Bruce')"
      )

      @database.execute(
        "INSERT INTO releases (id, title, year) VALUES
          (1, 'Songs For A Tailor', 1969),
          (2, 'Why Dontcha', 1972)"
      )

      @database.execute(
        "INSERT INTO release_artists (release_id, artist_id, role)
         VALUES (1, 245, 'Main')"
      )

      @database.execute(
        "INSERT INTO credits (release_id, artist_id, credited_name, role)
         VALUES (2, 245, 'Jack Bruce', 'Bass')"
      )
    end

    it "identifies direct artist releases and individual credits" do
      browser = CollectionBrowser.new(@database)
      releases = browser.artist_releases(245)

      expect(releases.length).to eq(2)

      direct_release = releases.find { |release| release["release_id"] == 1 }
      credited_release = releases.find { |release| release["release_id"] == 2 }

      expect(direct_release["association_type"]).to eq("Direct artist")
      expect(credited_release["association_type"]).to eq("Individual credit")
    end

    it "returns no releases for an artist with no associations" do
      browser = CollectionBrowser.new(@database)

      expect(browser.artist_releases(999)).to be_empty
    end
  end
end
