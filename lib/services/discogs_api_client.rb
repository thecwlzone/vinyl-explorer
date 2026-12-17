
require "net/http"
require "json"
require "uri"

class DiscogsApiClient
  BASE_URL = "https://api.discogs.com"
  USER_AGENT = "VinylExplorer/1.0"

  OPEN_TIMEOUT = 10
  READ_TIMEOUT = 30
  MAX_RETRIES = 5
  DEFAULT_RETRY_DELAY = 2

  RETRYABLE_STATUS_CODES = [ "429", "500", "502", "503", "504" ].freeze

  def initialize(token: ENV["DISCOGS_TOKEN"])
    @token = token
  end


  def get(resource, id)
    uri = URI("#{BASE_URL}/#{resource}/#{id}")
    attempts = 0

    loop do
      begin
        response = request(uri)
      rescue Net::OpenTimeout, Net::ReadTimeout,
             SocketError, SystemCallError, EOFError, IOError => error
        raise "Discogs network failure after #{attempts} retries: #{error.class}" \
          if attempts >= MAX_RETRIES

        attempts += 1
        delay = DEFAULT_RETRY_DELAY * (2**(attempts - 1))

        puts "Discogs network error: #{error.class}. " \
             "Retry #{attempts}/#{MAX_RETRIES} in #{delay} seconds."

        sleep delay
        next
      end

      if response.is_a?(Net::HTTPSuccess)
        return JSON.parse(response.body)
      end

      unless RETRYABLE_STATUS_CODES.include?(response.code) &&
             attempts < MAX_RETRIES
        raise "Discogs API error: HTTP #{response.code}"
      end

      attempts += 1
      delay = retry_delay(response, attempts)

      puts "Discogs API returned HTTP #{response.code}. " \
           "Retry #{attempts}/#{MAX_RETRIES} in #{delay} seconds."

      sleep delay
    end
  end
  private

  def request(uri)
    request = Net::HTTP::Get.new(uri)
    request["User-Agent"] = USER_AGENT
    request["Accept"] = "application/json"
    request["Authorization"] = "Discogs token=#{@token}" if @token

    Net::HTTP.start(
      uri.hostname,
      uri.port,
      use_ssl: true,
      open_timeout: OPEN_TIMEOUT,
      read_timeout: READ_TIMEOUT
    ) do |http|
      http.request(request)
    end
  end

  def retry_delay(response, attempt)
    if response.code == "429"
      retry_after = response["Retry-After"].to_s
      delay = Integer(retry_after, 10) rescue 0
      return delay if delay.positive?
    end

    DEFAULT_RETRY_DELAY * (2**(attempt - 1))
  end
end
