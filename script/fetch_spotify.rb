#!/usr/bin/env ruby
# frozen_string_literal: true

# Build-time fetch of Spotify listening data -> _data/spotify.json, read by the Spotify
# tiles on /me/. Trades the SPOTIFY_REFRESH_TOKEN secret (from script/spotify_auth.rb)
# for a short-lived access token, then pulls top artists and top tracks for all three
# ranges plus recent plays.
# Every section is optional: one that fails (missing scope, API change) is left out and
# its tile hides. Artwork is downloaded into assets/images/me/spotify/ so visitors never
# load from Spotify. NON-FATAL: total failure warns and exits 0, old file untouched.

require "net/http"
require "json"
require "uri"
require "time"
require "base64"
require "fileutils"

ROOT = File.expand_path("..", __dir__)
OUT = File.join(ROOT, "_data/spotify.json")
ART = File.join(ROOT, "assets/images/me/spotify")
API = "https://api.spotify.com/v1"
RANGES = { "short_term" => "Last 4 weeks", "medium_term" => "Last 6 months", "long_term" => "All time" }.freeze
TOP = 10

def warn_skip(msg)
  warn "[fetch_spotify] SKIP: #{msg}. The /me/ Spotify tiles keep their last data."
  exit 0
end

def note(msg) = warn("[fetch_spotify] #{msg}")

def env!(name)
  v = ENV[name].to_s.strip
  warn_skip("no #{name}") if v.empty?
  v
end

def request(uri, req)
  req["User-Agent"] = "akashem06.github.io-build"
  Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 10, read_timeout: 20) { |h| h.request(req) }
end

# Refresh token -> access token.
def access_token(id, secret, refresh)
  uri = URI("https://accounts.spotify.com/api/token")
  req = Net::HTTP::Post.new(uri)
  req["Authorization"] = "Basic #{Base64.strict_encode64("#{id}:#{secret}")}"
  req.set_form_data("grant_type" => "refresh_token", "refresh_token" => refresh)
  body = JSON.parse(request(uri, req).body)
  warn_skip("token refresh failed: #{body["error_description"] || body["error"]}") unless body["access_token"]
  note("token scopes: #{body["scope"]}")
  body["access_token"]
end

# GET an API path; returns parsed JSON or nil (logged) on any error.
def api(token, path)
  uri = URI("#{API}#{path}")
  req = Net::HTTP::Get.new(uri)
  req["Authorization"] = "Bearer #{token}"
  res = request(uri, req)
  return JSON.parse(res.body) if res.is_a?(Net::HTTPSuccess)

  note("#{path.split("?").first}: HTTP #{res.code}, section left out")
  nil
rescue StandardError => e
  note("#{path}: #{e.class}, section left out")
  nil
end

# The smallest image at least `min` px wide (Spotify lists sizes largest first).
def pick_image(images, min = 160)
  list = Array(images).sort_by { |i| i["width"].to_i }
  (list.find { |i| i["width"].to_i >= min } || list.last)&.dig("url")
end

# Downloads artwork once into assets/images/me/spotify/<id>.jpg; returns its site path or nil.
def local_art(id, url)
  return nil if url.nil? || id.nil?

  path = File.join(ART, "#{id}.jpg")
  unless File.exist?(path)
    uri = URI(url)
    res = request(uri, Net::HTTP::Get.new(uri))
    return nil unless res.is_a?(Net::HTTPSuccess)

    FileUtils.mkdir_p(ART)
    File.binwrite(path, res.body)
  end
  "/assets/images/me/spotify/#{id}.jpg"
rescue StandardError
  nil
end

def artist_entry(a)
  { "name" => a["name"], "url" => a.dig("external_urls", "spotify"),
    "image" => local_art(a["id"], pick_image(a["images"])) }
end

def track_entry(t)
  album = t["album"] || {}
  { "name" => t["name"], "artists" => Array(t["artists"]).map { |a| a["name"] }.join(", "),
    "url" => t.dig("external_urls", "spotify"), "album" => album["name"],
    "image" => local_art(album["id"], pick_image(album["images"], 120)) }
end

def recent(token)
  items = api(token, "/me/player/recently-played?limit=30")&.dig("items")
  return nil unless items

  seen = []
  items.each_with_object([]) do |item, out|
    t = item["track"]
    next if t.nil? || seen.include?(t["id"])

    seen << t["id"]
    out << track_entry(t).merge("played_at" => item["played_at"]) if out.size < TOP
  end
end

begin
  token = access_token(env!("SPOTIFY_CLIENT_ID"), env!("SPOTIFY_CLIENT_SECRET"), env!("SPOTIFY_REFRESH_TOKEN"))
  me = api(token, "/me") || {}

  artists = RANGES.keys.to_h { |r| [r, api(token, "/me/top/artists?time_range=#{r}&limit=#{TOP}")&.dig("items")] }
                  .compact.transform_values { |list| list.map { |a| artist_entry(a) } }
  tracks = RANGES.keys.to_h { |r| [r, api(token, "/me/top/tracks?time_range=#{r}&limit=#{TOP}")&.dig("items")] }
                 .compact.transform_values { |list| list.map { |t| track_entry(t) } }
  warn_skip("no top artists or tracks returned") if artists.empty? && tracks.empty?

  out = {
    "generated_at" => Time.now.utc.iso8601,
    "profile_url"  => me.dig("external_urls", "spotify"),
    "ranges"       => RANGES.map { |k, label| { "key" => k, "label" => label } },
    "top_artists"  => artists,
    "top_tracks"   => tracks,
    "recent"       => recent(token)
  }.compact
  File.write(OUT, JSON.pretty_generate(out) + "\n")
  puts "[fetch_spotify] wrote #{OUT}: #{artists.size} artist ranges, #{tracks.size} track ranges, " \
       "#{out["recent"]&.size || 0} recent."
rescue StandardError => e
  warn_skip("#{e.class}: #{e.message}")
end
