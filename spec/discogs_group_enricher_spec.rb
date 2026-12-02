
require "sqlite3"
require_relative "../lib/services/discogs_group_enricher"

RSpec.describe DiscogsGroupEnricher do
  before do
    @database = SQLite3::Database.new(":memory:")
    @database.results_as_hash = true
    @database.execute("PRAGMA foreign_keys = ON")

    @database.execute_batch(<<~SQL)
      CREATE TABLE releases (
        id INTEGER PRIMARY KEY,
        discogs_release_id INTEGER
      );

      CREATE TABLE artists (
        id INTEGER PRIMARY KEY,
        discogs_artist_id INTEGER UNIQUE,
        name TEXT NOT NULL
      );

      CREATE TABLE groups (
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

      CREATE TABLE release_groups (
        release_id INTEGER NOT NULL REFERENCES releases(id),
        group_id INTEGER NOT NULL REFERENCES groups(id),
        role TEXT NOT NULL DEFAULT '',
        PRIMARY KEY (release_id, group_id, role)
      );

      CREATE TABLE group_members (
        group_id INTEGER NOT NULL REFERENCES groups(id),
        artist_id INTEGER NOT NULL REFERENCES artists(id),
        membership_notes TEXT,
        PRIMARY KEY (group_id, artist_id)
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
    SQL

    @enricher = described_class.new(@database, token: "test-token")

    @profile = {
      "id" => 500,
      "name" => "Example Band",
      "members" => [
        { "id" => 501, "name" => "Member One", "active" => true },
        { "id" => 502, "name" => "Member Two", "active" => false }
      ]
    }
  end

  after do
    @database.close
  end

  def add_release(release_id = 1)
    @database.execute(
      "INSERT INTO releases (id, discogs_release_id) VALUES (?, ?)",
      [ release_id, release_id + 1000 ]
    )
  end

  def group_id
    @database.get_first_value(
      "SELECT id FROM groups WHERE discogs_artist_id = ?",
      [ 500 ]
    )
  end

  describe "#enrich" do
    it "creates a group and its member records" do
      result = @enricher.enrich(500, profile: @profile)

      expect(result[:group]).to eq("Example Band")
      expect(result[:discogs_artist_id]).to eq(500)
      expect(result[:members]).to eq(2)
      expect(result[:release_links]).to eq(0)

      expect(
        @database.get_first_value(
          "SELECT COUNT(*) FROM groups WHERE discogs_artist_id = 500"
        )
      ).to eq(1)

      members = @database.execute(
        "SELECT a.name, gm.membership_notes " \
        "FROM group_members gm " \
        "JOIN artists a ON a.id = gm.artist_id " \
        "WHERE gm.group_id = ? ORDER BY a.name",
        [ group_id ]
      )

      expect(members.map { |row| row["name"] })
        .to eq([ "Member One", "Member Two" ])

      expect(members.map { |row| row["membership_notes"] })
        .to eq([ "Active member", "Former member" ])
    end

    it "migrates an existing artist association to the group" do
      add_release

      @database.execute(
        "INSERT INTO artists (id, name) VALUES (?, ?)",
        [ 10, "Example Band" ]
      )

      @database.execute(
        "INSERT INTO release_artists (release_id, artist_id, role) VALUES (?, ?, ?)",
        [ 1, 10, "Primary artist" ]
      )

      result = @enricher.enrich(500, profile: @profile)

      expect(result[:release_links]).to eq(1)

      expect(
        @database.get_first_value(
          "SELECT COUNT(*) FROM release_groups WHERE release_id = 1 AND group_id = ?",
          [ group_id ]
        )
      ).to eq(1)

      expect(
        @database.get_first_value(
          "SELECT COUNT(*) FROM release_artists WHERE artist_id = 10"
        )
      ).to eq(0)

      expect(
        @database.get_first_value(
          "SELECT COUNT(*) FROM artists WHERE id = 10"
        )
      ).to eq(0)
    end

    it "preserves the release credit role during migration" do
      add_release

      @database.execute(
        "INSERT INTO artists (id, name) VALUES (?, ?)",
        [ 10, "Example Band" ]
      )

      @database.execute(
        "INSERT INTO release_artists (release_id, artist_id, role) VALUES (?, ?, ?)",
        [ 1, 10, "Featured artist" ]
      )

      @enricher.enrich(500, profile: @profile)

      role = @database.get_first_value(
        "SELECT role FROM release_groups WHERE release_id = 1 AND group_id = ?",
        [ group_id ]
      )

      expect(role).to eq("Featured artist")
    end

    it "reuses an existing group with the same name and no Discogs ID" do
      @database.execute(
        "INSERT INTO groups (discogs_artist_id, name) VALUES (?, ?)",
        [ nil, "Example Band" ]
      )

      original_id = @database.last_insert_row_id

      @enricher.enrich(500, profile: @profile)

      expect(group_id).to eq(original_id)

      expect(
        @database.get_first_value("SELECT COUNT(*) FROM groups")
      ).to eq(1)
    end

    it "reuses existing artists and updates their Discogs IDs" do
      @database.execute(
        "INSERT INTO artists (discogs_artist_id, name) VALUES (?, ?)",
        [ nil, "Member One" ]
      )

      original_id = @database.last_insert_row_id

      @enricher.enrich(500, profile: @profile)

      artist = @database.get_first_row(
        "SELECT id, discogs_artist_id FROM artists WHERE name = ?",
        [ "Member One" ]
      )

      expect(artist["id"]).to eq(original_id)
      expect(artist["discogs_artist_id"]).to eq(501)
    end

    it "refuses to migrate an artist with existing credits" do
      add_release

      @database.execute(
        "INSERT INTO artists (id, name) VALUES (?, ?)",
        [ 10, "Example Band" ]
      )

      @database.execute(
        "INSERT INTO credits (release_id, artist_id, role) VALUES (?, ?, ?)",
        [ 1, 10, "Guitar" ]
      )

      expect {
        @enricher.enrich(500, profile: @profile)
      }.to raise_error(
        RuntimeError,
        /Cannot migrate Example Band/
      )

      expect(
        @database.get_first_value("SELECT COUNT(*) FROM groups")
      ).to eq(0)

      expect(
        @database.get_first_value("SELECT COUNT(*) FROM artists WHERE id = 10")
      ).to eq(1)

      expect(
        @database.get_first_value("SELECT COUNT(*) FROM group_members")
      ).to eq(0)

      expect(
        @database.get_first_value("SELECT COUNT(*) FROM release_artists")
      ).to eq(0)
    end

    it "does not create duplicate groups or memberships when run repeatedly" do
      @enricher.enrich(500, profile: @profile)
      @enricher.enrich(500, profile: @profile)

      expect(
        @database.get_first_value("SELECT COUNT(*) FROM groups")
      ).to eq(1)

      expect(
        @database.get_first_value("SELECT COUNT(*) FROM artists")
      ).to eq(2)

      expect(
        @database.get_first_value("SELECT COUNT(*) FROM group_members")
      ).to eq(2)
    end

    it "rejects a profile without a members array" do
      invalid_profile = {
        "id" => 500,
        "name" => "Example Band"
      }

      expect {
        @enricher.enrich(500, profile: invalid_profile)
      }.to raise_error(
        RuntimeError,
        /no members array/
      )

      expect(
        @database.get_first_value("SELECT COUNT(*) FROM groups")
      ).to eq(0)
    end

    it "rejects a member without a name and rolls back the transaction" do
      invalid_profile = {
        "id" => 500,
        "name" => "Example Band",
        "members" => [
          { "id" => 501, "name" => "Member One", "active" => true },
          { "id" => 502, "active" => true }
        ]
      }

      expect {
        @enricher.enrich(500, profile: invalid_profile)
      }.to raise_error(RuntimeError, /Discogs member has no name/)

      expect(
        @database.get_first_value("SELECT COUNT(*) FROM groups")
      ).to eq(0)

      expect(
        @database.get_first_value("SELECT COUNT(*) FROM artists")
      ).to eq(0)

      expect(
        @database.get_first_value("SELECT COUNT(*) FROM group_members")
      ).to eq(0)
    end

    it "uses a supplied profile without fetching it from Discogs" do
      allow(@enricher).to receive(:fetch_artist)

      @enricher.enrich(500, profile: @profile)

      expect(@enricher).not_to have_received(:fetch_artist)
    end
  end
end
