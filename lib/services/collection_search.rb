
class CollectionSearch
  def initialize(database)
    @database = database
  end

  # Search for releases by title, artist, label, or catalog number.
  def search(query)
    query = query.to_s.strip
    return [] if query.empty?

    pattern = "%#{query}%"

    @database.execute(
      <<~SQL,
        SELECT
          r.id,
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
          ) AS artists,
          COUNT(DISTINCT ci.id) AS copies
        FROM releases r
        JOIN collection_items ci
          ON ci.release_id = r.id
        WHERE
          r.title LIKE ?
          OR r.label LIKE ?
          OR r.catalog_number LIKE ?
          OR EXISTS (
            SELECT 1
            FROM release_artists ra
            JOIN artists a ON a.id = ra.artist_id
            WHERE ra.release_id = r.id
              AND a.name LIKE ?
          )
          OR EXISTS (
            SELECT 1
            FROM release_groups rg
            JOIN groups g ON g.id = rg.group_id
            WHERE rg.release_id = r.id
              AND g.name LIKE ?
          )
        GROUP BY r.id
        ORDER BY r.title COLLATE NOCASE
      SQL
      [ pattern, pattern, pattern, pattern, pattern ]
    )
  end

  # Find releases credited to an individual artist.
  def search_artist(name)
    name = name.to_s.strip
    return [] if name.empty?

    @database.execute(
      <<~SQL,
        SELECT DISTINCT
          r.id,
          r.discogs_release_id,
          r.title,
          r.year,
          r.label,
          GROUP_CONCAT(DISTINCT a.name) AS artists
        FROM artists a
        JOIN release_artists ra
          ON ra.artist_id = a.id
        JOIN releases r
          ON r.id = ra.release_id
        JOIN collection_items ci
          ON ci.release_id = r.id
        WHERE a.name LIKE ?
        GROUP BY r.id
        ORDER BY r.title COLLATE NOCASE
      SQL
      [ "%#{name}%" ]
    )
  end

  # Find collection entries associated with a musician through
  # direct artist credits, band membership, or individual credits.

  def search_musician(name)
    name = name.to_s.strip
    return [] if name.empty?

    pattern = "%#{name}%"

    @database.execute(
      <<~SQL,
        WITH musician_matches AS (

          -- 1. Direct artist credits
          SELECT
            ci.id AS collection_item_id,
            'Direct artist' AS match_type,
            a.name AS matched_name,
            ra.role AS credit_role,
            NULL AS track_position,
            'Release-level' AS credit_level
          FROM artists a
          JOIN release_artists ra
            ON ra.artist_id = a.id
          JOIN collection_items ci
            ON ci.release_id = ra.release_id
          WHERE a.name LIKE ? COLLATE NOCASE

          UNION ALL

          -- 2. Band membership
          SELECT
            ci.id AS collection_item_id,
            'Band membership' AS match_type,
            g.name AS matched_name,
            gm.membership_notes AS credit_role,
            NULL AS track_position,
            'Group membership' AS credit_level
          FROM artists a
          JOIN group_members gm
            ON gm.artist_id = a.id
          JOIN groups g
            ON g.id = gm.group_id
          JOIN release_groups rg
            ON rg.group_id = g.id
          JOIN collection_items ci
            ON ci.release_id = rg.release_id
          WHERE a.name LIKE ? COLLATE NOCASE

          UNION ALL

          -- 3. Release-level and track-level credits
          SELECT
            ci.id AS collection_item_id,
            'Individual credit' AS match_type,
            COALESCE(a.name, c.credited_name) AS matched_name,
            COALESCE(c.role, c.description, '') AS credit_role,
            c.track_position,
            CASE
              WHEN c.track_position IS NULL
                THEN 'Release-level'
              ELSE 'Track-level'
            END AS credit_level
          FROM credits c
          LEFT JOIN artists a
            ON a.id = c.artist_id
          JOIN collection_items ci
            ON ci.release_id = c.release_id
          WHERE
            a.name LIKE ? COLLATE NOCASE
            OR c.credited_name LIKE ? COLLATE NOCASE
        )

          SELECT
            ci.id AS collection_item_id,
            r.id AS release_id,
            r.discogs_release_id,
            r.title,
            r.year,
            r.label,
            r.catalog_number,

            GROUP_CONCAT(
              DISTINCT
              mm.match_type || ': ' ||
              mm.matched_name ||
              CASE
                WHEN mm.credit_role IS NOT NULL
                  AND mm.credit_role != ''
                THEN ' (' || mm.credit_role || ')'
                ELSE ''
              END ||
              CASE
                WHEN mm.track_position IS NOT NULL
                THEN ' [Track ' || mm.track_position || ']'
                ELSE ''
              END ||
              ' {' || mm.credit_level || '}'
            ) AS match_details,

            json_group_array(
              json_object(
                'match_type', mm.match_type,
                'matched_name', mm.matched_name,
                'credit_role', mm.credit_role,
                'track_position', mm.track_position,
                'credit_level', mm.credit_level
              )
            ) AS matches

          FROM musician_matches mm
          JOIN collection_items ci
            ON ci.id = mm.collection_item_id
          JOIN releases r
            ON r.id = ci.release_id
          GROUP BY ci.id
          ORDER BY r.title COLLATE NOCASE
      SQL
      [ pattern, pattern, pattern, pattern ]
    )
  end
end
