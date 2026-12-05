#!/usr/bin/env ruby
# frozen_string_literal: true

# Build-time fetch of a PUBLIC Monkeytype profile -> _data/monkeytype.json, read by
# the typing tile on /me/. The profile endpoint needs no key. Username comes from
# ENV["MONKEYTYPE_USER"], else `social.monkeytype` in _config.yml.
# NON-FATAL: any failure warns and exits 0 without touching the old file, so the
# tile keeps its last good numbers (or simply hides) and the deploy never blocks.

require "net/http"
require "json"
require "uri"
require "time"
require "yaml"

OUT = File.expand_path("../_data/monkeytype.json", __dir__)
DURATIONS = %w[15 30 60 120].freeze

def warn_skip(msg)
  warn "[fetch_monkeytype] SKIP: #{msg}. The /me/ typing tile keeps its last data."
  exit 0
end

# Best English WPM run for one timed mode, or nil.
def best_run(runs)
  Array(runs).max_by { |r| r["wpm"].to_f }
end

user = ENV["MONKEYTYPE_USER"]
if user.nil? || user.empty?
  cfg = YAML.load_file(File.expand_path("../_config.yml", __dir__)) || {}
  user = cfg.dig("social", "monkeytype")
end
warn_skip("no username (set social.monkeytype in _config.yml)") if user.to_s.strip.empty?

begin
  uri = URI("https://api.monkeytype.com/users/#{URI.encode_www_form_component(user)}/profile")
  res = Net::HTTP.start(uri.host, uri.port, use_ssl: true, read_timeout: 20) do |http|
    http.get(uri.request_uri, "User-Agent" => "akashem06.github.io-build")
  end
  warn_skip("HTTP #{res.code}") unless res.is_a?(Net::HTTPSuccess)

  data = JSON.parse(res.body)["data"] || warn_skip("empty profile")
  times = data.dig("personalBests", "time") || {}
  bests = DURATIONS.filter_map do |secs|
    run = best_run(times[secs])
    next unless run

    { "seconds" => secs.to_i, "wpm" => run["wpm"].round, "acc" => run["acc"].round(1) }
  end
  warn_skip("no timed personal bests yet") if bests.empty?

  stats = data["typingStats"] || {}
  out = {
    "generated_at" => Time.now.utc.iso8601,
    "username"     => data["name"],
    "profile_url"  => "https://monkeytype.com/profile/#{data["name"]}",
    "bests"        => bests,
    "tests"        => stats["completedTests"].to_i,
    "minutes"      => (stats["timeTyping"].to_f / 60).round
  }
  File.write(OUT, JSON.pretty_generate(out) + "\n")
  puts "[fetch_monkeytype] wrote #{OUT}: #{bests.size} bests, #{out["tests"]} tests."
rescue StandardError => e
  warn_skip("#{e.class}: #{e.message}")
end
