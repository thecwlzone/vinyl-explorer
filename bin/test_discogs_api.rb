
require_relative "../lib/services/discogs_api_client"

release_id = ARGV[0]

unless release_id && release_id.match?(/\A\d+\z/)
  abort "Usage: ruby bin/test_discogs_api.rb RELEASE_ID"
end

begin
  client = DiscogsApiClient.new
  release = client.get("releases", release_id)

  puts "API request successful."

  puts "\nRelease:"
  puts "  ID:      #{release["id"]}"
  puts "  Title:   #{release["title"]}"
  puts "  Year:    #{release["year"]}"
  puts "  Country: #{release["country"]}"
  puts "  Genres:  #{release["genres"]&.join(", ")}"
  puts "  Styles:  #{release["styles"]&.join(", ")}"

  puts "\nArtists:"
  (release["artists"] || []).each do |artist|
    puts "  #{artist["name"]} (Discogs ID: #{artist["id"]})"
  end

  puts "\nAdditional credits:"
  (release["extraartists"] || []).each do |artist|
    puts "  #{artist["name"]} — #{artist["role"]}"
  end
rescue StandardError => error
  warn "Discogs API test failed: #{error.message}"
  exit 1
end

