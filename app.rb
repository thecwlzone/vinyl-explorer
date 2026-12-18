
require "json"
require "bundler/setup"
require "sinatra"
require "sqlite3"
require_relative "lib/services/collection_browser"
require_relative "lib/services/collection_search"
set :bind, "127.0.0.1"
set :port, 4567

database_path = File.expand_path("db/vinyl.sqlite3", __dir__)

DATABASE = SQLite3::Database.new(database_path)
DATABASE.results_as_hash = true

helpers do
  def h(value)
    Rack::Utils.escape_html(value.to_s)
  end

  def positive_integer(value)
    return nil unless value.is_a?(String)
    return nil unless /\A[1-9]\d*\z/.match?(value)

    number = value.to_i

    number if number <= 9_223_372_036_854_775_807
  end
end

before do
  headers(
    "Content-Security-Policy" =>
      "default-src 'self'; " \
      "script-src 'self'; " \
      "style-src 'self'; " \
      "img-src 'self' data:; " \
      "object-src 'none'; " \
      "base-uri 'self'; " \
      "frame-ancestors 'none'",
    "X-Content-Type-Options" => "nosniff",
    "Referrer-Policy" => "strict-origin-when-cross-origin"
  )
end

get "/" do
  browser = CollectionBrowser.new(DATABASE)

  page_param = params.fetch("page", "1")
  @page = positive_integer(page_param)

  halt 400, "Invalid page number" unless @page

  @sort = params.fetch("sort", "title")

  unless %w[title artist year].include?(@sort)
    @sort = "title"
  end

  @per_page = 20
  @total_records = browser.count
  @total_pages = (@total_records.to_f / @per_page).ceil
  @page = [ @page, [ @total_pages, 1 ].max ].min

  @collection = browser.all(
    page: @page,
    per_page: @per_page,
    sort: @sort
  )

  @page_title = "My Collection"
  erb :index
end

get "/releases/:id" do
  browser = CollectionBrowser.new(DATABASE)

  id = positive_integer(params[:id])
  halt 404, "Release not found" unless id

  @release = browser.find(id)

  halt 404, "Release not found" unless @release

  @credits = browser.credits(@release["release_id"])
  @release_entities = browser.release_entities(@release["release_id"])

  @page_title = @release["title"]
  erb :release
end

get "/artists/:id" do
  browser = CollectionBrowser.new(DATABASE)

  id = positive_integer(params[:id])
  halt 404, "Artist not found" unless id

  @artist = browser.find_artist(id)

  halt 404, "Artist not found" unless @artist

  @releases = browser.artist_releases(@artist["artist_id"])
  @groups = browser.artist_groups(@artist["artist_id"])

  @page_title = @artist["name"]
  erb :artist
end

get "/groups/:id" do
  browser = CollectionBrowser.new(DATABASE)

  id = positive_integer(params[:id])
  halt 404, "Group not found" unless id

  @group = browser.find_group(id)

  halt 404, "Group not found" unless @group

  @members = browser.group_members(@group["group_id"])
  @releases = browser.group_releases(@group["group_id"])

  @page_title = @group["name"]
  erb :group
end

get "/search" do
  search = CollectionSearch.new(DATABASE)

  @query = params["q"].to_s.strip

  halt 400, "Search query is too long (maximum 200 characters)" if @query.length > 200

  @search_type = params.fetch("type", "collection")

  unless %w[collection musician].include?(@search_type)
    @search_type = "collection"
  end

  @results =
    if @search_type == "musician"
      search.search_musician(@query)
    else
      search.search(@query)
    end

  @page_title = "Search Results"
  erb :search
end

get "/health" do
  result = DATABASE.get_first_value(
    "SELECT COUNT(*) FROM collection_items"
  )

  "Database connection OK. Collection entries: #{result}"
end
