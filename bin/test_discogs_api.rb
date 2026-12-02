
require "net/http"
require "json"
require "uri"

release_id = ARGV[0]

unless release_id
  abort "Usage: ruby bin/test_discogs_api.rb RELEASE_ID"
end

uri = URI("https://api.discogs.com/releases/#{release_id}")

request = Net::HTTP::Get.new(uri)
request["User-Agent"] = "VinylExplorer/1.0"
request["Accept"] = "application/json"

token = ENV["DISCOGS_TOKEN"]
request["Authorization"] = "Discogs token=#{token}" if token

response = Net::HTTP.start(
  uri.hostname,
  uri.port,
  use_ssl: true
) do |http|
  http.request(request)
end

puts "HTTP status: #{response.code}"
puts "Rate limit remaining: #{response["X-Discogs-Ratelimit-Remaining"]}"

unless response.is_a?(Net::HTTPSuccess)
  puts response.body
  exit 1
end

release = JSON.parse(response.body)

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
