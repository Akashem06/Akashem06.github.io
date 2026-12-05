#!/usr/bin/env ruby
# frozen_string_literal: true

# One-time helper: get a Spotify REFRESH TOKEN for the /me/ Spotify tile. Run it on your
# own machine, never in CI. It opens Spotify's login page, you approve read-only access
# to your top items and recent plays, Spotify redirects back to a tiny local server on
# 127.0.0.1:9876, and the script prints the refresh token. Save that as the
# SPOTIFY_REFRESH_TOKEN repo secret. Nothing is written to disk.
#
# Needs your app's Client ID and Client Secret (developer.spotify.com/dashboard, app
# Settings) in the environment, and the app's Redirect URI set to exactly
# http://127.0.0.1:9876/callback (set SPOTIFY_AUTH_PORT to use another port, and change
# the Redirect URI to match)
#
#   $env:SPOTIFY_CLIENT_ID = "..."; $env:SPOTIFY_CLIENT_SECRET = "..."
#   ruby script/spotify_auth.rb

require "webrick"
require "net/http"
require "json"
require "uri"
require "securerandom"
require "base64"

PORT = Integer(ENV.fetch("SPOTIFY_AUTH_PORT", "9876"))
REDIRECT = "http://127.0.0.1:#{PORT}/callback"
SCOPES = "user-top-read user-read-recently-played"

ID = ENV["SPOTIFY_CLIENT_ID"].to_s.strip
SECRET = ENV["SPOTIFY_CLIENT_SECRET"].to_s.strip
abort "Set SPOTIFY_CLIENT_ID and SPOTIFY_CLIENT_SECRET first (see the top of this file)." if ID.empty? || SECRET.empty?

# Swaps the one-time login code for tokens; returns the parsed JSON.
def exchange(code)
  uri = URI("https://accounts.spotify.com/api/token")
  req = Net::HTTP::Post.new(uri)
  req["Authorization"] = "Basic #{Base64.strict_encode64("#{ID}:#{SECRET}")}"
  req.set_form_data("grant_type" => "authorization_code", "code" => code, "redirect_uri" => REDIRECT)
  res = Net::HTTP.start(uri.host, uri.port, use_ssl: true) { |http| http.request(req) }
  JSON.parse(res.body)
end

# Opens the URL in the default browser without passing it through a shell.
def open_browser(url)
  if Gem.win_platform?
    system("rundll32", "url.dll,FileProtocolHandler", url)
  elsif RUBY_PLATFORM.include?("darwin")
    system("open", url)
  else
    system("xdg-open", url)
  end
end

state = SecureRandom.hex(16)
auth_url = "https://accounts.spotify.com/authorize?" + URI.encode_www_form(
  "client_id" => ID, "response_type" => "code", "redirect_uri" => REDIRECT,
  "scope" => SCOPES, "state" => state
)

server = WEBrick::HTTPServer.new(BindAddress: "127.0.0.1", Port: PORT,
                                 Logger: WEBrick::Log.new(nil, 0), AccessLog: [])
server.mount_proc("/callback") do |req, res|
  res["Content-Type"] = "text/plain; charset=utf-8"
  if req.query["state"] != state
    res.body = "State mismatch, run the script again."
  elsif req.query["error"]
    res.body = "Spotify said: #{req.query["error"]}. Run the script again."
  else
    tokens = exchange(req.query["code"])
    if tokens["refresh_token"]
      puts "\nYour refresh token (save it as the SPOTIFY_REFRESH_TOKEN repo secret):\n\n"
      puts tokens["refresh_token"]
      puts
      res.body = "Done. Go back to your terminal, the refresh token is printed there. You can close this tab."
    else
      res.body = "No refresh token came back: #{tokens["error_description"] || tokens["error"]}"
    end
  end
  Thread.new { sleep 0.5; server.shutdown }
end

puts "Opening Spotify's login page. If nothing opens, paste this into your browser:\n\n#{auth_url}\n\n"
open_browser(auth_url)
trap("INT") { server.shutdown }
server.start
