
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

  def release_entities(release_id)
    @database.execute(
      <<~SQL,
        SELECT
          'artist' AS entity_type,
          a.id AS entity_id,
          a.name AS entity_name
        FROM release_artists ra
        JOIN artists a
          ON a.id = ra.artist_id
        WHERE ra.release_id = ?
        AND NOT EXISTS (
          SELECT 1
          FROM groups g
          WHERE g.discogs_artist_id = a.discogs_artist_id
        )

        UNION

        SELECT
          'group' AS entity_type,
          g.id AS entity_id,
          g.name AS entity_name
        FROM release_groups rg
        JOIN groups g
          ON g.id = rg.group_id
        WHERE rg.release_id = ?

        ORDER BY entity_name COLLATE NOCASE
      SQL
      [ release_id, release_id ]
    )
  end

  def find_artist(artist_id)
    @database.get_first_row(
      <<~SQL,
        SELECT
          id AS artist_id,
          discogs_artist_id,
          name
        FROM artists
        WHERE id = ?
      SQL
      [ artist_id ]
    )
  end

  def find_group(group_id)
    @database.get_first_row(
      <<~SQL,
        SELECT
          id AS group_id,
          discogs_artist_id,
          name
        FROM groups
        WHERE id = ?
      SQL
      [ group_id ]
    )
  end

  def group_members(group_id)
    @database.execute(
      <<~SQL,
        SELECT
          a.id AS artist_id,
          a.name AS artist_name,
          gm.membership_notes
        FROM group_members gm
        JOIN artists a
          ON a.id = gm.artist_id
        WHERE gm.group_id = ?
        ORDER BY a.name COLLATE NOCASE
      SQL
      [ group_id ]
    )
  end

  def group_releases(group_id)
    @database.execute(
      <<~SQL,
        SELECT
          r.id AS release_id,
          r.title,
          r.year,
          r.label,
          r.catalog_number,
          rg.role
        FROM release_groups rg
        JOIN releases r
          ON r.id = rg.release_id
        WHERE rg.group_id = ?
        ORDER BY r.title COLLATE NOCASE
      SQL
      [ group_id ]
    )
  end

  def artist_releases(artist_id)
    @database.execute(
      <<~SQL,
        SELECT
          r.id AS release_id,
          r.title,
          r.year,
          r.label,
          r.catalog_number,
          CASE
            WHEN EXISTS (
              SELECT 1
              FROM release_artists ra
              WHERE ra.release_id = r.id
                AND ra.artist_id = ?
            )
            THEN 'Direct artist'
            ELSE 'Individual credit'
          END AS association_type
        FROM releases r
        WHERE EXISTS (
          SELECT 1
          FROM release_artists ra
          WHERE ra.release_id = r.id
            AND ra.artist_id = ?
        )
        OR EXISTS (
          SELECT 1
          FROM credits c
          WHERE c.release_id = r.id
            AND c.artist_id = ?
        )
        ORDER BY r.title COLLATE NOCASE
      SQL
      [ artist_id, artist_id, artist_id ]
    )
  end

  def artist_groups(artist_id)
    @database.execute(
      <<~SQL,
        SELECT
          g.id AS group_id,
          g.name AS group_name,
          gm.membership_notes
        FROM group_members gm
        JOIN groups g
          ON g.id = gm.group_id
        WHERE gm.artist_id = ?
        ORDER BY g.name COLLATE NOCASE
      SQL
      [ artist_id ]
    )
  end

  def credits(release_id)
    @database.execute(
      <<~SQL,
        SELECT
          c.track_position,
          a.id AS artist_id,
          COALESCE(a.name, c.credited_name) AS credited_name,
          c.role,
          c.description
        FROM credits c
        LEFT JOIN artists a
          ON a.id = c.artist_id
        WHERE c.release_id = ?
        ORDER BY
          CASE WHEN c.track_position IS NULL THEN 0 ELSE 1 END,
          c.track_position,
          credited_name COLLATE NOCASE
      SQL
      [ release_id ]
    )
  end
end
