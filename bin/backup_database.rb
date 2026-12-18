
require "bundler/setup"
require "sqlite3"
require "fileutils"

project_root = File.expand_path("..", __dir__)

database_path = File.join(project_root, "db", "vinyl.sqlite3")
backup_directory = File.join(project_root, "backups")

unless File.file?(database_path)
  abort "Database not found: #{database_path}"
end

FileUtils.mkdir_p(backup_directory)

timestamp = Time.now.strftime("%Y%m%d_%H%M%S")
backup_path = File.join(
  backup_directory,
  "vinyl_#{timestamp}.sqlite3"
)

source = SQLite3::Database.new(database_path)
destination = SQLite3::Database.new(backup_path)

backup = nil

begin
  backup = SQLite3::Backup.new(destination, "main", source, "main")
  backup.step(-1)
ensure
  backup&.finish
  source.close
  destination.close
end

unless File.file?(backup_path) && File.size(backup_path).positive?
  abort "Backup failed: no valid backup file was created."
end

verification_db = SQLite3::Database.new(backup_path)

begin
  integrity_result = verification_db.get_first_value(
    "PRAGMA integrity_check;"
  )
ensure
  verification_db.close
end

unless integrity_result == "ok"
  abort "Backup verification failed: #{integrity_result}"
end

puts "Database backup completed."
puts "Location: #{backup_path}"
puts "Size:     #{File.size(backup_path)} bytes"

