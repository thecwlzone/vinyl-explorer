
require "net/http"
require "json"
require_relative "../lib/services/discogs_api_client"

RSpec.describe DiscogsApiClient do
  subject(:client) { described_class.new(token: "test-token") }

  before do
    allow(client).to receive(:sleep)
  end

  def response_for(code, body: "{}", retry_after: nil)
    response_class = {
      "200" => Net::HTTPOK,
      "429" => Net::HTTPTooManyRequests,
      "500" => Net::HTTPInternalServerError,
      "503" => Net::HTTPServiceUnavailable,
      "404" => Net::HTTPNotFound
    }.fetch(code)

    response = response_class.new("1.1", code, "Test response")
    response.instance_variable_set(:@body, body)
    response.instance_variable_set(:@read, true)
    response["Retry-After"] = retry_after if retry_after

    response
  end

  describe "#get" do
    it "returns parsed JSON for a successful response" do
      response = response_for("200", body: '{"id":123,"name":"Test"}')

      allow(client).to receive(:request).and_return(response)

      result = client.get("artists", 123)

      expect(result).to eq("id" => 123, "name" => "Test")
    end

    it "retries HTTP 429 and respects Retry-After" do
      rate_limited = response_for("429", retry_after: "3")
      success = response_for("200", body: '{"id":123}')

      allow(client).to receive(:request)
        .and_return(rate_limited, success)

      expect(client).to receive(:sleep).with(3)

      result = client.get("artists", 123)

      expect(result).to eq("id" => 123)
      expect(client).to have_received(:request).twice
    end

    it "retries temporary HTTP 5xx responses" do
      unavailable = response_for("503")
      success = response_for("200", body: '{"id":123}')

      allow(client).to receive(:request)
        .and_return(unavailable, success)

      result = client.get("artists", 123)

      expect(result).to eq("id" => 123)
      expect(client).to have_received(:request).twice
    end

    it "retries transient network errors" do
      success = response_for("200", body: '{"id":123}')

      allow(client).to receive(:request).and_invoke(
        ->(*) { raise Net::ReadTimeout },
        ->(*) { success }
      )

      result = client.get("artists", 123)

      expect(result).to eq("id" => 123)
      expect(client).to have_received(:request).twice
    end

    it "stops after the configured retry limit" do
      unavailable = response_for("503")

      allow(client).to receive(:request).and_return(unavailable)

      expect {
        client.get("artists", 123)
      }.to raise_error(/HTTP 503/)

      expect(client).to have_received(:request)
        .exactly(described_class::MAX_RETRIES + 1).times
    end

    it "does not retry permanent HTTP errors" do
      not_found = response_for("404")

      allow(client).to receive(:request).and_return(not_found)

      expect {
        client.get("artists", 123)
      }.to raise_error(/HTTP 404/)

      expect(client).to have_received(:request).once
    end
  end
end
