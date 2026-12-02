
require "net/http"
require "json"
require "uri"
require "time"

class DiscogsReleaseEnricher
  def initialize(database, token: ENV["DISCOGS_TOKEN"])
    @database = database
    @token = token
  end


  def enrich(discogs_release_id)
    local_release = @database.get_first_row(
      "SELECT id FROM releases WHERE discogs_release_id = ?",
      [ discogs_release_id ]
    )

    raise "Local release not found: #{discogs_release_id}" unless local_release

    release_id = local_release["id"]

    begin
      release = fetch_release(discogs_release_id)

      counts = { release: 0, track: 0 }

      @database.transaction do
        @database.execute(
          <<~SQL,
            UPDATE releases
            SET title = ?,
                year = ?,
                label = ?,
                catalog_number = ?,
                format = ?,
                country = ?,
                genres = ?,
                styles = ?,
                updated_at = ?
            WHERE id = ?
          SQL
          [
            release["title"],
            release["year"],
            release.dig("labels", 0, "name"),
            release.dig("labels", 0, "catno"),
            release_formats(release),
            release["country"],
            release["genres"]&.join(", "),
            release["styles"]&.join(", "),
            Time.now.utc.iso8601,
            release_id
          ]
        )

        associate_primary_artists(release_id, release["artists"] || [])

        counts = import_credits(
          release_id,
          release["extraartists"] || [],
          release["tracklist"] || []
        )
      end

      record_enrichment_status(release_id, "success")

      {
        discogs_release_id: discogs_release_id,
        title: release["title"],
        artists: (release["artists"] || []).map { |artist| artist["name"] },
        release_credits: counts[:release],
        track_credits: counts[:track]
      }
    rescue StandardError => e
      record_enrichment_status(release_id, "failed", e.message)
      raise
    end
  end

  private

  def record_enrichment_status(release_id, status, error_message = nil)
    now = Time.now.utc.iso8601
    enriched_at = status == "success" ? now : nil

    @database.execute(
      <<~SQL,
        INSERT INTO release_enrichment_status (
          release_id, status, enriched_at, error_message, updated_at
        )
        VALUES (?, ?, ?, ?, ?)
        ON CONFLICT(release_id) DO UPDATE SET
          status = excluded.status,
          enriched_at = COALESCE(excluded.enriched_at, release_enrichment_status.enriched_at),
          error_message = excluded.error_message,
          updated_at = excluded.updated_at
      SQL
      [ release_id, status, enriched_at, error_message, now ]
    )
  end

  def fetch_release(discogs_release_id)
    uri = URI("https://api.discogs.com/releases/#{discogs_release_id}")

    max_retries = 5
    attempt = 0

    loop do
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
      ) do |http|
        http.request(request)
      end

      if response.is_a?(Net::HTTPSuccess)
        return JSON.parse(response.body)
      end

      retryable = response.code == "429" || response.code.start_with?("5")

      unless retryable && attempt < max_retries
        raise "Discogs API error: HTTP #{response.code} — #{response.body}"
      end

      retry_after = response["Retry-After"]
      delay = retry_after ? retry_after.to_i : 2**(attempt + 1)

      attempt += 1

      puts "Discogs API returned HTTP #{response.code}. " \
           "Retry #{attempt}/#{max_retries} in #{delay} seconds."

      sleep delay
    end
  end

  def release_formats(release)
    (release["formats"] || []).map do |format|
      ([ format["name"] ] + (format["descriptions"] || [])).compact.join(", ")
    end.join("; ")
  end

  def associate_primary_artists(release_id, artists)
    artists.each do |artist|
      group = if artist["id"]
        @database.get_first_row(
          "SELECT id FROM groups WHERE discogs_artist_id = ?",
          [ artist["id"] ]
        )
      end

      if group
        @database.execute(
          <<~SQL,
            INSERT OR IGNORE INTO release_groups
              (release_id, group_id, role)
            VALUES (?, ?, ?)
          SQL
          [ release_id, group["id"], "Primary artist" ]
        )
        next
      end

      artist_id = find_or_create_artist(artist)
      next unless artist_id

      @database.execute(
        <<~SQL,
          INSERT OR IGNORE INTO release_artists
            (release_id, artist_id, role)
          VALUES (?, ?, ?)
        SQL
        [ release_id, artist_id, "Primary artist" ]
      )
    end
  end

  def import_credits(release_id, release_credits, tracklist)
    # Replace the previous API-imported credit snapshot.
    @database.execute(
      "DELETE FROM credits WHERE release_id = ?",
      [ release_id ]
    )

    counts = { release: 0, track: 0 }

    release_credits.each do |credit|
      insert_credit(
        release_id,
        credit,
        credit["role"],
        credit["tracks"],
        nil
      )

      counts[:release] += 1
    end

    tracklist.each do |track|
      counts[:track] += import_track_and_subtracks(
        release_id,
        track
      )
    end

    counts
  end

  def import_track_and_subtracks(release_id, track)
    count = 0
    position = track["position"]

    # Track-level main artists.
    (track["artists"] || []).each do |artist|
      role = artist["role"].to_s.strip
      role = "Track artist" if role.empty?

      insert_credit(
        release_id,
        artist,
        role,
        nil,
        position
      )

      count += 1
    end

    # Track-level additional artists.
    (track["extraartists"] || []).each do |credit|
      insert_credit(
        release_id,
        credit,
        credit["role"],
        nil,
        position
      )

      count += 1
    end

    # Handle nested tracks, if present.
    (track["sub_tracks"] || []).each do |subtrack|
      count += import_track_and_subtracks(
        release_id,
        subtrack
      )
    end

    count
  end

  def insert_credit(release_id, credit, role, description, track_position)
    artist_id = find_or_create_artist(credit)

    @database.execute(
      <<~SQL,
        INSERT INTO credits (
          release_id,
          artist_id,
          credited_name,
          role,
          description,
          track_position
        )
        VALUES (?, ?, ?, ?, ?, ?)
      SQL
      [
        release_id,
        artist_id,
        credited_name(credit),
        role,
        description,
        track_position
      ]
    )
  end

  def credited_name(credit)
    anv = credit["anv"].to_s.strip

    anv.empty? ? credit["name"] : anv
  end

  def find_or_create_artist(artist)
    discogs_artist_id = artist["id"]
    artist_name = artist["name"]

    return nil unless artist_name

    if discogs_artist_id
      existing = @database.get_first_row(
        "SELECT id FROM artists WHERE discogs_artist_id = ?",
        [ discogs_artist_id ]
      )

      return existing["id"] if existing
    end

    existing = @database.get_first_row(
      <<~SQL,
        SELECT id
        FROM artists
        WHERE discogs_artist_id IS NULL
          AND name = ?
      SQL
      [ artist_name ]
    )

    if existing
      artist_id = existing["id"]

      if discogs_artist_id
        @database.execute(
          "UPDATE artists SET discogs_artist_id = ? WHERE id = ?",
          [ discogs_artist_id, artist_id ]
        )
      end

      return artist_id
    end

    @database.execute(
      "INSERT INTO artists (discogs_artist_id, name) VALUES (?, ?)",
      [ discogs_artist_id, artist_name ]
    )

    @database.last_insert_row_id
  end
end
