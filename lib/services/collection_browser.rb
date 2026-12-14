
class CollectionBrowser
  def initialize(database)
    @database = database
  end

  def all(page: 1, per_page: 20, sort: "title")
    order_by = {
      "title" => "r.title COLLATE NOCASE",
      "artist" => "artists COLLATE NOCASE",
      "year" => "r.year"
    }

    sort_column = order_by.fetch(sort, order_by["title"])
    page = [ page.to_i, 1 ].max
    offset = (page - 1) * per_page

    @database.execute(
      <<~SQL,
        SELECT
          ci.id AS collection_item_id,
          ci.collection_folder,
          ci.date_added,
          ci.rating,
          r.id AS release_id,
          r.discogs_release_id,
          r.title,
          r.year,
          r.label,
          r.catalog_number,
          r.format,
          (
            SELECT GROUP_CONCAT(name, ', ')
            FROM (
            SELECT DISTINCT a.name AS name
            FROM release_artists ra
            JOIN artists a ON a.id = ra.artist_id
            WHERE ra.release_id = r.id

            UNION

            SELECT DISTINCT g.name AS name
            FROM release_groups rg
            JOIN groups g ON g.id = rg.group_id
            WHERE rg.release_id = r.id
          )
        ) AS artists
        FROM collection_items ci
        JOIN releases r
          ON r.id = ci.release_id
        GROUP BY ci.id
        ORDER BY #{sort_column}
        LIMIT ? OFFSET ?
      SQL
      [ per_page, offset ]
    )
  end

  def count
    @database.get_first_value(
      "SELECT COUNT(*) FROM collection_items"
    )
  end
  def find(release_id)
    @database.get_first_row(
      <<~SQL,
        SELECT
          r.id AS release_id,
          r.discogs_release_id,
          r.title,
          r.year,
          r.label,
          r.catalog_number,
          r.format,
          r.country,
          r.genres,
          r.styles,
          (
            SELECT GROUP_CONCAT(name, ', ')
            FROM (
              SELECT DISTINCT a.name AS name
              FROM release_artists ra
              JOIN artists a ON a.id = ra.artist_id
              WHERE ra.release_id = r.id

              UNION

              SELECT DISTINCT g.name AS name
              FROM release_groups rg
              JOIN groups g ON g.id = rg.group_id
              WHERE rg.release_id = r.id
            )
          ) AS artists
        FROM releases r
        WHERE r.id = ?
      SQL
      [ release_id ]
    )
  end
end
