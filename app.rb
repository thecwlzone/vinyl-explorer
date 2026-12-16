
require "json"
require "bundler/setup"
require "sinatra"
require "sqlite3"
require_relative "lib/services/collection_browser"
require_relative "lib/services/collection_search"

database_path = File.expand_path("db/vinyl.sqlite3", __dir__)

DATABASE = SQLite3::Database.new(database_path)
DATABASE.results_as_hash = true

get "/" do
  browser = CollectionBrowser.new(DATABASE)

  @page = [ params.fetch("page", "1").to_i, 1 ].max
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
  @release = browser.find(params[:id].to_i)

  halt 404, "Release not found" unless @release

  @credits = browser.credits(@release["release_id"])
  @release_entities = browser.release_entities(@release["release_id"])

  @page_title = @release["title"]
  erb :release
end

get "/artists/:id" do
  browser = CollectionBrowser.new(DATABASE)

  @artist = browser.find_artist(params[:id].to_i)

  halt 404, "Artist not found" unless @artist

  @releases = browser.artist_releases(@artist["artist_id"])
  @groups = browser.artist_groups(@artist["artist_id"])

  @page_title = @artist["name"]
  erb :artist
end

get "/groups/:id" do
  browser = CollectionBrowser.new(DATABASE)

  @group = browser.find_group(params[:id].to_i)

  halt 404, "Group not found" unless @group

  @members = browser.group_members(@group["group_id"])
  @releases = browser.group_releases(@group["group_id"])

  @page_title = @group["name"]
  erb :group
end

get "/search" do
  search = CollectionSearch.new(DATABASE)

  @query = params["q"].to_s.strip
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
