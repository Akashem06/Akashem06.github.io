#!/usr/bin/env ruby
# frozen_string_literal: true

# Build-time fetch of Steam playtime -> _data/steam.json, read by the "Most played" tile
# on /me/. Calls IPlayerService/GetOwnedGames with the STEAM_API_KEY secret (the key
# never reaches the page) for the SteamID64 in `social.steam` (_config.yml), keeps the
# top games by total hours, and downloads their banners into assets/images/me/steam/ so
# visitors never load anything from Valve. Needs "Game details" set to Public on Steam.
# NON-FATAL: any failure warns and exits 0 without touching the old file.

require "net/http"
require "json"
require "uri"
require "time"
require "yaml"
require "fileutils"

ROOT = File.expand_path("..", __dir__)
OUT = File.join(ROOT, "_data/steam.json")
BANNERS = File.join(ROOT, "assets/images/me/steam")
TOP = 8

def warn_skip(msg)
  warn "[fetch_steam] SKIP: #{msg}. The /me/ Most played tile keeps its last data."
  exit 0
end

def http_get(url)
  uri = URI(url)
  Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 10, read_timeout: 20) do |http|
    http.get(uri.request_uri, "User-Agent" => "akashem06.github.io-build")
  end
end

# Saves the game's 460x215 store banner locally; returns its site path, or nil.
def fetch_banner(appid)
  path = File.join(BANNERS, "#{appid}.jpg")
  return "/assets/images/me/steam/#{appid}.jpg" if File.exist?(path)

  res = http_get("https://cdn.cloudflare.steamstatic.com/steam/apps/#{appid}/header.jpg")
  return nil unless res.is_a?(Net::HTTPSuccess) && res["content-type"].to_s.start_with?("image/")

  FileUtils.mkdir_p(BANNERS)
  File.binwrite(path, res.body)
  "/assets/images/me/steam/#{appid}.jpg"
rescue StandardError
  nil
end

key = ENV["STEAM_API_KEY"].to_s.strip
warn_skip("no STEAM_API_KEY") if key.empty?
cfg = YAML.load_file(File.join(ROOT, "_config.yml")) || {}
steamid = cfg.dig("social", "steam").to_s.strip
warn_skip("no social.steam SteamID64 in _config.yml") if steamid.empty?

begin
  res = http_get("https://api.steampowered.com/IPlayerService/GetOwnedGames/v1/" \
                 "?key=#{URI.encode_www_form_component(key)}&steamid=#{steamid}" \
                 "&include_appinfo=1&include_played_free_games=1&format=json")
  warn_skip("HTTP #{res.code}") unless res.is_a?(Net::HTTPSuccess)

  games = JSON.parse(res.body).dig("response", "games")
  warn_skip("no games returned (is Game details set to Public?)") if games.nil? || games.empty?

  played = games.select { |g| g["playtime_forever"].to_i.positive? }
  top = played.sort_by { |g| -g["playtime_forever"].to_i }.first(TOP).map do |g|
    { "name"  => g["name"],
      "hours" => (g["playtime_forever"].to_i / 60.0).round,
      "url"   => "https://store.steampowered.com/app/#{g["appid"]}/",
      "image" => fetch_banner(g["appid"]) }
  end

  out = {
    "generated_at" => Time.now.utc.iso8601,
    "profile_url"  => "https://steamcommunity.com/profiles/#{steamid}/",
    "games"        => games.size,
    "hours"        => (played.sum { |g| g["playtime_forever"].to_i } / 60.0).round,
    "top"          => top
  }
  File.write(OUT, JSON.pretty_generate(out) + "\n")
  puts "[fetch_steam] wrote #{OUT}: #{top.size} top games, #{out["games"]} owned, #{out["hours"]} h."
rescue StandardError => e
  warn_skip("#{e.class}: #{e.message}")
end
