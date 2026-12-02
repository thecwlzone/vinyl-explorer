
require "net/http"
require "json"
require "uri"
require "time"

class DiscogsGroupEnricher
  def initialize(database, token: ENV["DISCOGS_TOKEN"])
    @database = database
    @token = token
  end

  def enrich(discogs_artist_id, profile: nil)
    profile ||= fetch_artist(discogs_artist_id)
    members = profile["members"] || []

    raise "Discogs artist profile has no members array" unless profile.key?("members")

    result = {
      group: profile["name"],
      discogs_artist_id: profile["id"],
      members: members.length,
      release_links: 0
    }

    @database.transaction do
      group_id = find_or_create_group(profile)

      migrate_existing_artist(profile["name"], group_id)

      members.each do |member|
        artist_id = find_or_create_artist(member)

        @database.execute(
          <<~SQL,
            INSERT OR IGNORE INTO group_members
              (group_id, artist_id, membership_notes)
            VALUES (?, ?, ?)
          SQL
          [
            group_id,
            artist_id,
            member["active"] ? "Active member" : "Former member"
          ]
        )
      end

      result[:release_links] = @database.changes

      # Count the group's collection releases.
      result[:release_links] = @database.get_first_value(
        "SELECT COUNT(*) FROM release_groups WHERE group_id = ?",
        [ group_id ]
      )
    end

    result
  end

  private

  def fetch_artist(discogs_artist_id)
    uri = URI("https://api.discogs.com/artists/#{discogs_artist_id}")
    request = Net::HTTP::Get.new(uri)
    request["User-Agent"] = "VinylExplorer/1.0"
    request["Accept"] = "application/json"
    request["Authorization"] = "Discogs token=#{@token}" if @token

    response = Net::HTTP.start(
      uri.hostname,
      uri.port,
      use_ssl: true,
      open_timeout: 10,
      read_timeout: 30
    ) { |http| http.request(request) }

    unless response.is_a?(Net::HTTPSuccess)
      raise "Discogs API error: HTTP #{response.code} — #{response.body}"
    end

    JSON.parse(response.body)
  end

  def find_or_create_group(profile)
    existing = @database.get_first_row(
      "SELECT id FROM groups WHERE discogs_artist_id = ?",
      [ profile["id"] ]
    )

    return existing["id"] if existing

    existing = @database.get_first_row(
      <<~SQL,
        SELECT id FROM groups
        WHERE discogs_artist_id IS NULL AND name = ?
      SQL
      [ profile["name"] ]
    )

    if existing
      @database.execute(
        "UPDATE groups SET discogs_artist_id = ? WHERE id = ?",
        [ profile["id"], existing["id"] ]
      )
      return existing["id"]
    end

    @database.execute(
      "INSERT INTO groups (discogs_artist_id, name) VALUES (?, ?)",
      [ profile["id"], profile["name"] ]
    )

    @database.last_insert_row_id
  end

  def migrate_existing_artist(group_name, group_id)
    existing = @database.get_first_row(
      "SELECT id FROM artists WHERE name = ?",
      [ group_name ]
    )

    return unless existing

    artist_id = existing["id"]

    credit_count = @database.get_first_value(
      "SELECT COUNT(*) FROM credits WHERE artist_id = ?",
      [ artist_id ]
    )

    membership_count = @database.get_first_value(
      "SELECT COUNT(*) FROM group_members WHERE artist_id = ?",
      [ artist_id ]
    )

    if credit_count.positive? || membership_count.positive?
      raise "Cannot migrate #{group_name}: existing artist record has credit or membership references"
    end

    links = @database.execute(
      "SELECT release_id, role FROM release_artists WHERE artist_id = ?",
      [ artist_id ]
    )

    links.each do |link|
      @database.execute(
        <<~SQL,
          INSERT OR IGNORE INTO release_groups
            (release_id, group_id, role)
          VALUES (?, ?, ?)
        SQL
        [ link["release_id"], group_id, link["role"] ]
      )
    end

    @database.execute(
      "DELETE FROM release_artists WHERE artist_id = ?",
      [ artist_id ]
    )

    @database.execute(
      "DELETE FROM artists WHERE id = ?",
      [ artist_id ]
    )
  end

  def find_or_create_artist(member)
    discogs_artist_id = member["id"]
    artist_name = member["name"]

    raise "Discogs member has no name" unless artist_name

    existing = @database.get_first_row(
      "SELECT id FROM artists WHERE discogs_artist_id = ?",
      [ discogs_artist_id ]
    )

    return existing["id"] if existing

    existing = @database.get_first_row(
      <<~SQL,
        SELECT id FROM artists
        WHERE discogs_artist_id IS NULL AND name = ?
      SQL
      [ artist_name ]
    )

    if existing
      @database.execute(
        "UPDATE artists SET discogs_artist_id = ? WHERE id = ?",
        [ discogs_artist_id, existing["id"] ]
      )
      return existing["id"]
    end

    @database.execute(
      "INSERT INTO artists (discogs_artist_id, name) VALUES (?, ?)",
      [ discogs_artist_id, artist_name ]
    )

    @database.last_insert_row_id
  end
end
