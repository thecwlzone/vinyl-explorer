
require "net/http"
require "json"
require "uri"
require "time"
require_relative "discogs_group_enricher"

class DiscogsGroupDiscovery
  def initialize(database, token: ENV["DISCOGS_TOKEN"])
    @database = database
    @token = token
    @group_enricher = DiscogsGroupEnricher.new(database, token: token)
  end

  def discover
    results = {
      releases_checked: 0,
      artist_profiles_checked: 0,
      groups_found: 0,
      groups_enriched: 0,
      errors: []
    }

    found_groups = {}

    collection_release_ids.each do |release_id|
      begin
        artists = release_artists(release_id)

        artists.each do |artist|
          artist_id = artist["id"]
          next unless artist_id
          next if artist["name"] == "Various"

          begin
            profile = artist_profile(artist_id, results)
          rescue StandardError => e
            results[:errors] << {
            release_id: release_id,
            message: "Artist #{artist_id}: #{e.message}"
            }
            next
          end
          next unless profile
          next unless profile.key?("members")
          next if profile["members"].empty?

          found_groups[profile["id"]] = profile
        end

        results[:releases_checked] += 1
      rescue StandardError => e
        results[:errors] << {
          release_id: release_id,
          message: e.message
        }
      end
    end

    found_groups.each do |discogs_artist_id, profile|
      begin
        unless group_already_enriched?(discogs_artist_id)
          @group_enricher.enrich(discogs_artist_id, profile: profile)
          results[:groups_enriched] += 1
        end
      rescue StandardError => e
        results[:errors] << {
          release_id: nil,
          message: "Group #{profile["name"]} (#{discogs_artist_id}): #{e.message}"
        }
      end
    end

    results[:groups_found] = found_groups.length
    results
  end

  private

  def collection_release_ids
    rows = @database.execute(<<~SQL)
      SELECT DISTINCT r.discogs_release_id
      FROM releases r
      JOIN collection_items ci ON ci.release_id = r.id
      WHERE r.discogs_release_id IS NOT NULL
      ORDER BY r.discogs_release_id
    SQL

    rows.map { |row| row["discogs_release_id"] }
  end

  def release_artists(release_id)
    cached = @database.get_first_row(
      "SELECT artists_json FROM discogs_release_profiles WHERE discogs_release_id = ?",
      [ release_id ]
    )

    return JSON.parse(cached["artists_json"]) if cached

    release = fetch_resource("releases", release_id)
    artists = release["artists"] || []

    @database.execute(
      <<~SQL,
        INSERT OR REPLACE INTO discogs_release_profiles
          (discogs_release_id, artists_json, checked_at)
        VALUES (?, ?, ?)
      SQL
      [ release_id, JSON.generate(artists), Time.now.utc.iso8601 ]
    )

    artists
  end

  def artist_profile(artist_id, results)
    cached = @database.get_first_row(
      "SELECT name, members_json FROM discogs_artist_profiles WHERE discogs_artist_id = ?",
      [ artist_id ]
    )

    if cached
      return {
        "id" => artist_id,
        "name" => cached["name"],
        "members" => JSON.parse(cached["members_json"])
      }
    end

    profile = fetch_resource("artists", artist_id)
    members = profile["members"] || []

    @database.execute(
      <<~SQL,
        INSERT OR REPLACE INTO discogs_artist_profiles
          (discogs_artist_id, name, is_group, members_json, checked_at)
        VALUES (?, ?, ?, ?, ?)
      SQL
      [
        artist_id,
        profile["name"],
        members.empty? ? 0 : 1,
        JSON.generate(members),
        Time.now.utc.iso8601
      ]
    )

    results[:artist_profiles_checked] += 1
    profile
  end

  def group_already_enriched?(discogs_artist_id)
    !@database.get_first_value(
      "SELECT id FROM groups WHERE discogs_artist_id = ?",
      [ discogs_artist_id ]
    ).nil?
  end

  def fetch_resource(resource, id)
    uri = URI("https://api.discogs.com/#{resource}/#{id}")
    request = Net::HTTP::Get.new(uri)
    request["User-Agent"] = "VinylExplorer/1.0"
    request["Accept"] = "application/json"
    request["Authorization"] = "Discogs token=#{@token}" if @token

    attempts = 0

    loop do
      attempts += 1
      sleep 1.1

      response = Net::HTTP.start(
        uri.hostname,
        uri.port,
        use_ssl: true,
        open_timeout: 10,
        read_timeout: 30
      ) { |http| http.request(request) }

      if response.code == "429"
        raise "Discogs rate limit exceeded after retry" if attempts >= 3

        retry_after = response["Retry-After"].to_i
        retry_after = 60 if retry_after <= 0

        puts "Discogs rate limit reached. Waiting #{retry_after} seconds."
        sleep retry_after
        next
      end

      unless response.is_a?(Net::HTTPSuccess)
        raise "Discogs API error: HTTP #{response.code} — #{response.body}"
      end

      return JSON.parse(response.body)
    end
  end
end
