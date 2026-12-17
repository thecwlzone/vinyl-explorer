
# Vinyl Explorer

Vinyl Explorer is a Ruby application for searching and exploring a personal vinyl record collection imported from Discogs.

Its search functionality is designed to go beyond Discogs' standard collection search by finding releases through primary artist associations, band membership, and individual musician credits.

The project currently provides a local SQLite database, Discogs import and enrichment tools, and collection search services. A browser-based interface is planned.

This project was produced by Christopher W Lehman using OpenAI's ChatGPT GPT-6 LLM.

## Features

- Import a Discogs collection CSV.
- Update existing collection records without creating duplicates.
- Search releases by title and artist.
- Find releases through direct artist associations.
- Find releases through band membership.
- Find releases through individual musician credits.
- Discover groups and their members using the Discogs API.
- Enrich releases with metadata and release- and track-level credits.
- Track enrichment status so successful releases are not unnecessarily processed again.

## Technology

- Ruby 4.0.9
- SQLite with FTS5 full-text search
- Discogs API
- Ruby Net::HTTP for API requests
- Sinatra for the local browser interface
- RSpec for testing
- mise for Ruby version management

The application uses Sinatra to provide a local browser interface for
searching and browsing the collection. The interface uses the existing
service classes and SQLite database.

## Architecture

The application is organized around three main components:

1. **SQLite database** — Stores collection items, releases, artists, groups,
   memberships, credits, Discogs profile caches, and enrichment status.
2. **Service classes** — Handle collection searching, browsing, Discogs API
   requests, release enrichment, group enrichment, and group discovery.
3. **Command-line scripts** — Import collection data, back up and migrate
   the database, and run Discogs discovery, enrichment, and diagnostic tasks.

The Sinatra browser interface uses the existing services and SQLite database
to provide a local graphical interface for browsing and searching the
collection.

## Installation

### Requirements

- Ruby 4.0.9
- SQLite3
- Bundler
- A Discogs account and personal API token for enrichment

### Clone the repository

```bash
git clone https://github.com/thecwlzone/vinyl-explorer.git
cd vinyl-explorer
```

### Install Ruby

The repository includes a `mise.toml` file specifying the Ruby version.

If you use mise:

```bash
mise install
```

### Install dependencies

```bash
bundle install
```

### Initialize the database

For a new installation, create the SQLite database using the schema:

```bash
sqlite3 db/vinyl.sqlite3 < db/schema.sql
```

**Important:** Run this command only when creating a new database. Do not use it as a routine update command against an existing database containing collection data.

## Discogs API configuration

Release enrichment and group discovery use the Discogs API.

Set your personal Discogs API token in the environment:

```bash
export DISCOGS_TOKEN="your_discogs_token"

## Importing and updating your collection

The collection import process uses a CSV export from Discogs.

### 1. Export your collection

Export your collection from Discogs as a CSV file.

Place the exported file here:

```text
data/imports/discogs_collection.csv
```

The importer expects the standard Discogs collection export headers. Do not rename or remove the columns.

### 2. Import the collection

Run:

```bash
ruby bin/import_discogs_csv.rb
```

The script reads the CSV from its configured location and imports or updates collection records.

It reports:

- Imported records
- Updated records
- Skipped records
- Total records processed

The importer uses stable source identifiers to avoid creating duplicate collection entries when the same CSV is imported again.

### 3. Discover groups and band memberships

After importing the collection, run:

```bash
ruby bin/discover_discogs_groups.rb
```

This script examines the artists associated with collection releases and uses Discogs artist profiles to identify groups and their members.

It reports:

- Releases checked
- New artist profiles checked
- Group matches found
- Groups newly enriched
- Errors encountered

Artist and release profiles are cached locally to avoid unnecessary API requests during subsequent discovery runs.

### 4. Enrich collection releases

Run:

```bash
ruby bin/enrich_discogs_collection.rb
```

This script processes collection releases that have not been successfully enriched.

It retrieves release metadata and credits from Discogs, including individual track credits where available.

The enrichment process:

- Updates release metadata such as year, label, format, country, genres, and styles.
- Imports release-level credits.
- Imports track-level artist and musician credits.
- Records whether enrichment succeeded or failed.
- Skips releases already marked as successfully enriched.
- Allows previously failed releases to be retried.

The script observes Discogs API rate limits and includes retry handling for temporary API errors.

### Preview pending enrichment

To see which releases are waiting for enrichment without making API requests, run:

```bash
ruby bin/enrich_discogs_collection.rb --dry-run
```

This displays the pending releases and exits without contacting Discogs.

### Recommended update sequence

Whenever you export an updated collection from Discogs, use this sequence:

```bash
ruby bin/import_discogs_csv.rb
ruby bin/discover_discogs_groups.rb
ruby bin/enrich_discogs_collection.rb
```

Group discovery is run before release enrichment so that known groups can be associated correctly when release data is processed.

## Searching the collection

The collection search service is located at:

```text
lib/services/collection_search.rb
```

It supports:

- General collection searches.
- Artist searches.
- Musician searches.

Musician searches can identify a release through three types of association:

1. Direct artist credit.
2. Membership in a credited group.
3. Individual release or track credit.

Search results include details explaining why a release matched, including the relevant group membership or musician credit when applicable.


## Testing

Replace the testing section with:

```markdown
## Testing

Run the complete RSpec test suite:

```bash
bundle exec rspec

```


## Project structure

Replace the existing project structure listing with:

```text
vinyl-explorer/
├── bin/
│   ├── backup_database.rb
│   ├── discover_discogs_groups.rb
│   ├── enrich_discogs_collection.rb
│   ├── enrich_discogs_group.rb
│   ├── enrich_discogs_release.rb
│   ├── import_discogs_csv.rb
│   ├── migrate_collection_source_keys.rb
│   ├── test_collection_search.rb
│   └── test_discogs_api.rb
├── data/
│   └── imports/
│       └── discogs_collection.csv
├── db/
│   └── schema.sql
├── lib/
│   ├── importers/
│   │   └── discogs_csv_importer.rb
│   └── services/
│       ├── collection_browser.rb
│       ├── collection_search.rb
│       ├── discogs_api_client.rb
│       ├── discogs_group_discovery.rb
│       ├── discogs_group_enricher.rb
│       └── discogs_release_enricher.rb
├── spec/
├── public/
├── views/
├── app.rb
├── Gemfile
├── Gemfile.lock
├── mise.toml
└── README.md

## Backing up the database

The database contains the imported collection and all locally enriched information.

To create a backup:

```bash
cp db/vinyl.sqlite3 db/vinyl-backup.sqlite3
```

Database files and backups are excluded from Git by `.gitignore`.


## Backing up the database

The existing `cp` instructions should be replaced with the dedicated backup utility:

```markdown
## Backing up the database

The database contains the imported collection and all locally enriched
information.

Create a database backup using the backup utility:

```bash
bundle exec ruby bin/backup_database.rb

## Current project status

The collection import, search services, Discogs group discovery, and release enrichment functionality are implemented.

The current development collection contains 70 releases. The database has been enriched and audited, and the RSpec suite passes.

The next major development phase is the browser-based interface, which will make the collection searchable and browsable through a local web application.

