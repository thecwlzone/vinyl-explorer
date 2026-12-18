# Vinyl Explorer

Vinyl Explorer is a Ruby application for searching and exploring a personal vinyl record collection imported from Discogs.

Its search functionality goes beyond Discogs' standard collection search by finding releases through primary artist associations, band membership, and individual musician credits.

The application includes a local SQLite database, Discogs import and enrichment tools, collection search services, and a Sinatra-based browser interface.

This project was produced by Christopher W Lehman using OpenAI's ChatGPT GPT-6 LLM.

## Features

- Import a Discogs collection CSV.
- Update existing collection records without unnecessarily creating duplicates.
- Search releases by title and artist.
- Search by label and catalog number.
- Find releases through direct artist associations.
- Find releases through band membership.
- Find releases through individual musician credits.
- Discover groups and their members using the Discogs API.
- Enrich releases with metadata and release- and track-level credits.
- Cache Discogs artist and release profiles.
- Track enrichment status to avoid unnecessarily processing successful releases again.
- Browse the collection through a local web interface.
- Sort and paginate collection results.
- View release, artist, and group details.

## Technology

- Ruby 4.0.10
- SQLite with FTS5 full-text search
- Discogs API
- Ruby Net::HTTP for API requests
- Sinatra for the local browser interface
- RSpec for testing
- mise for Ruby version management

## Architecture

The application is organized around four main components:

1. **SQLite database** — Stores collection items, releases, artists, groups, memberships, credits, Discogs profile caches, and enrichment status.
2. **Service classes** — Handle collection searching, browsing, Discogs API requests, release enrichment, group enrichment, and group discovery.
3. **Command-line scripts** — Import collection data, back up and migrate the database, and run Discogs discovery, enrichment, and diagnostic tasks.
4. **Sinatra browser interface** — Provides a local graphical interface for browsing and searching the collection using the existing services and database.

## Installation

### Requirements

- Ruby 4.0.10
- SQLite3
- Bundler
- mise (recommended for Ruby version management)
- A Discogs account and personal API token for API enrichment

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
```

The token should be kept private and must not be committed to the repository.

For convenience, you may add the export command to your private shell configuration file (such as `~/.bashrc` or `~/.zshrc`) so the token is available in new terminal sessions. Never store the token in `mise.toml`, source code, README.md, or any other file tracked by Git.

You will need to set this environment variable again in each new terminal session unless you configure it in your shell environment.

### API request handling

All Discogs API requests use the shared service:

```text
lib/services/discogs_api_client.rb
```

The client provides:

- A consistent User-Agent and authorization header.
- Connection and response timeouts.
- Automatic retries for HTTP 429 and selected server errors.
- Automatic retries for transient network failures.
- Exponential backoff between retry attempts.
- Support for the Discogs `Retry-After` response header.

The client allows up to five retries after the initial request. HTTP errors that are not considered retryable, such as 404 responses, are reported without retrying.

To test the API connection and retrieve a release:

```bash
bundle exec ruby bin/test_discogs_api.rb RELEASE_ID
```

For example:

```bash
bundle exec ruby bin/test_discogs_api.rb 13457051
```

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
bundle exec ruby bin/import_discogs_csv.rb
```

The script reads the CSV from its configured location and imports or updates collection records.

It reports:

- Imported records
- Updated records
- Skipped records
- Total records processed

The importer uses a source key based on the Discogs release ID and the collection entry's Date Added value to identify existing records.

The Date Added field is required for records with a valid release ID. If it is missing, the importer stops rather than risk creating an incorrect collection identity.

### 3. Discover groups and band memberships

After importing the collection, run:

```bash
bundle exec ruby bin/discover_discogs_groups.rb
```

This script examines artists associated with collection releases and uses Discogs artist profiles to identify groups and their members.

Artist and release profiles are cached locally to avoid unnecessary API requests during subsequent discovery runs.

### 4. Enrich collection releases

Run:

```bash
bundle exec ruby bin/enrich_discogs_collection.rb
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

The shared Discogs API client provides timeout and retry handling for temporary API errors.

### Preview pending enrichment

To see which releases are waiting for enrichment without making API requests, run:

```bash
bundle exec ruby bin/enrich_discogs_collection.rb --dry-run
```

This displays the pending releases and exits without contacting Discogs.

### Recommended update sequence

Whenever you export an updated collection from Discogs, use this sequence:

```bash
bundle exec ruby bin/import_discogs_csv.rb
bundle exec ruby bin/discover_discogs_groups.rb
bundle exec ruby bin/enrich_discogs_collection.rb
```

Group discovery is run before release enrichment so that known groups can be associated correctly when release data is processed.

## Using the browser interface

Vinyl Explorer includes a local Sinatra application for browsing and searching the collection.

Start the application from the project directory:

```bash
bundle exec ruby app.rb
```

The application listens on `127.0.0.1` (localhost) on port `4567`. It is not exposed as a publicly accessible web service.

Open the application in a browser:

```text
http://localhost:4567
```

The browser interface provides:
- Collection browsing.
- Sorting by title, artist, and year.
- Pagination of collection results.
- Search functionality.
- Release detail pages.
- Artist detail pages.
- Group detail pages.

To stop the application, press `Ctrl+C` in the terminal where it is running.

### Health check

The health endpoint checks the database connection by querying the collection and returns the current number of collection entries.

Open:

```text
http://localhost:4567/health
```

A successful response looks like:

```text
Database connection OK. Collection entries: <count>
```

The collection count will change as releases are added or removed.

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

Run the complete RSpec test suite:

```bash
bundle exec rspec
```

The tests cover collection searching, CSV importing, Discogs API request handling, release enrichment, group enrichment, group discovery, and related database behavior.

The API client tests include retry behavior for rate limits, server errors, transient network failures, and retry limits.

## Database maintenance

### Backing up the database

The database contains the imported collection and all locally enriched information.

Create a database backup using the backup utility:

```bash
bundle exec ruby bin/backup_database.rb
```

The utility creates a timestamped backup in the `backups/` directory and verifies the backup database.

Database files and backups are excluded from Git by `.gitignore`.

### Restoring a database backup

If the database becomes corrupted or needs to be restored from a backup:

1. Stop the Sinatra application.
2. Preserve the current database before restoring, if it exists:

   ```bash
   if [ -f db/vinyl.sqlite3 ]; then
     cp db/vinyl.sqlite3 "backups/vinyl_before_restore_$(date +%Y%m%d_%H%M%S).sqlite3"
   fi
   ```
   ```
3. Identify the backup you want to restore from the `backups/` directory.
4. Verify the backup before restoring it:

   ```bash
   sqlite3 backups/vinyl_YYYYMMDD_HHMMSS.sqlite3 "PRAGMA integrity_check;"
   ```

   The expected result is `ok`.

5. Restore the backup:

   ```bash
   cp backups/vinyl_YYYYMMDD_HHMMSS.sqlite3 db/vinyl.sqlite3
   ```

6. Verify the restored database:

   ```bash
   sqlite3 db/vinyl.sqlite3 "PRAGMA integrity_check;"
   ```

   The expected result is `ok`.

7. Restart the application and check:

   ```text
   http://localhost:4567/health
   ```

   Confirm that the database connection succeeds and the collection count is correct.

Keep the pre-restoration database copy until the restored application has been verified.

### Collection source-key migration

The project includes a migration utility:

```bash
bundle exec ruby bin/migrate_collection_source_keys.rb
```

This utility migrates existing collection entries to the current source-key format.

It is intended for database maintenance when the source-key format changes, not as part of the routine collection update sequence.

Back up the database before running a migration.

### Database integrity check

SQLite can check database integrity with:

```bash
sqlite3 db/vinyl.sqlite3 "PRAGMA integrity_check;"
```

A healthy database returns:

```text
ok
```

## Project structure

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
│   ├── rubocop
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
├── public/
│   └── css/
│       └── style.css
├── spec/
│   ├── collection_browser_spec.rb
│   ├── collection_search_spec.rb
│   ├── discogs_api_client_spec.rb
│   ├── discogs_csv_importer_spec.rb
│   ├── discogs_group_discovery_spec.rb
│   ├── discogs_group_enricher_spec.rb
│   └── discogs_release_enricher_spec.rb
├── views/
│   ├── artist.erb
│   ├── group.erb
│   ├── index.erb
│   ├── layout.erb
│   ├── release.erb
│   └── search.erb
├── app.rb
├── Gemfile
├── Gemfile.lock
├── mise.toml
└── README.md
```

The SQLite database itself is created locally and is not included in the repository.

## Current project status

The following functionality is implemented:

- Discogs CSV collection importing and updating.
- SQLite database with FTS5 full-text search.
- Collection searching by release title, artist, label, and catalog number.
- Searching by band membership and individual musician credits.
- Discogs release enrichment.
- Discogs group discovery and membership enrichment.
- Shared Discogs API client with timeout and retry handling.
- Local Sinatra browser interface with collection browsing, sorting, pagination, and detail pages.
- Database backup and collection source-key migration utilities.

The current development collection contains 70 entries and 70 unique releases. The database has been enriched and audited.

The RSpec test suite passes, and database integrity, collection relationships, source-key uniqueness, browser functionality, and backup integrity have been verified.
