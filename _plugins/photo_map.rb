# frozen_string_literal: true

# Build-time data for the "Places I've photographed" map on /me/. Groups published
# photos by album (and by location inside an album, so Alberta gets one dot per spot),
# looks each up in _data/places.yml, projects it with the same Web Mercator maths as
# script/build_map_land.py, and merges dots that would overlap. Exposes
# site.data["photo_map"] = { width, height, markers, countries }. A place with no
# coordinates is skipped with a warning naming it, so the build never fails.

module Jekyll
  # Location string -> country. Shared with site_stats.rb.
  module Places
    COUNTRY_ALIASES = {
      "Alberta" => "Canada", "ON" => "Canada",
      "California" => "United States", "USA" => "United States", "MN" => "United States",
      "Paris" => "France", "SouthFrance" => "France",
      "England" => "United Kingdom", "Scotland" => "United Kingdom",
      "CanaryIslands" => "Spain", "Prague" => "Czechia"
    }.freeze

    def self.country(location)
      part = location.to_s.split(",").map(&:strip).last.to_s
      COUNTRY_ALIASES.fetch(part, part)
    end
  end

  class PhotoMapGenerator < Generator
    safe true
    priority :low

    MERGE_DISTANCE = 16 # map units; dots closer than this become one marker

    def generate(site)
      cfg = site.data["places"] || {}
      @map = cfg["map"]
      @coords = cfg["places"] || {}
      return unless @map

      spots = spots_for(site)
      site.data["photo_map"] = {
        "width"     => @map["width"],
        "height"    => height.round(1),
        "markers"   => merge(spots.select { |s| s["x"] }),
        "countries" => countries(spots)
      }
    end

    private

    # One entry per (album, location) pair, with its photo count and position.
    def spots_for(site)
      photos = (site.collections["galleries"]&.docs || []).select { |d| d.data["bucket"] == "photography" }
      groups = photos.group_by { |d| [d.data["album"].to_s, d.data["location"].to_s] }
      groups.map do |(album, location), docs|
        latlng = @coords[album] || @coords[location]
        Jekyll.logger.warn "photo_map:", "no coordinates for #{album} (#{location}), add it to _data/places.yml" unless latlng
        name = @coords.key?(album) ? album : location.split(",").first.to_s.strip
        spot = { "name" => name, "album" => album, "location" => location, "count" => docs.size,
                 "url" => "/photography/#album-#{Utils.slugify(album)}" }
        latlng ? spot.merge(project(*latlng)) : spot
      end
    end

    def merc_y(lat)
      Math.log(Math.tan(Math::PI / 4 + lat * Math::PI / 360))
    end

    def scale
      @map["width"] / ((@map["east"] - @map["west"]) * Math::PI / 180)
    end

    def height
      (merc_y(@map["north"]) - merc_y(@map["south"])) * scale
    end

    def project(lat, lng)
      { "x" => ((lng - @map["west"]) * Math::PI / 180 * scale).round(1),
        "y" => ((merc_y(@map["north"]) - merc_y(lat)) * scale).round(1) }
    end

    # Greedy merge, biggest first: a spot joins the first marker within MERGE_DISTANCE.
    def merge(spots)
      markers = []
      spots.sort_by { |s| -s["count"] }.each do |s|
        m = markers.find { |k| Math.hypot(k["x"] - s["x"], k["y"] - s["y"]) < MERGE_DISTANCE }
        if m
          m["count"] += s["count"]
          m["names"] << s["name"] unless m["names"].include?(s["name"])
        else
          markers << s.slice("x", "y", "count", "url").merge("names" => [s["name"]])
        end
      end
      markers.each do |m|
        m["r"] = (3.5 + Math.sqrt(m["count"]) * 0.75).round(1)
        m["label"] = m["names"].first(3).join(", ") + (m["names"].size > 3 ? " and #{m["names"].size - 3} more" : "")
        place_label(m)
      end
    end

    # Hover label above the dot (below it near the top edge), anchored inward near the sides.
    def place_label(m)
      edge = @map["width"] * 0.18
      m["anchor"] = if m["x"] < edge then "start" elsif m["x"] > @map["width"] - edge then "end" else "middle" end
      m["label_x"] = { "start" => m["x"] - 6, "end" => m["x"] + 6 }.fetch(m["anchor"], m["x"])
      m["label_y"] = m["y"] < 40 ? (m["y"] + m["r"] + 20).round(1) : (m["y"] - m["r"] - 9).round(1)
    end

    # Albums grouped by country, both ordered by photo count.
    def countries(spots)
      albums = spots.group_by { |s| s["album"] }.map do |album, ss|
        { "name" => album, "url" => ss.first["url"], "count" => ss.sum { |s| s["count"] },
          "country" => Places.country(ss.first["location"]) }
      end
      albums.group_by { |a| a["country"] }
            .map { |c, as| { "name" => c, "count" => as.sum { |a| a["count"] }, "albums" => as.sort_by { |a| -a["count"] } } }
            .sort_by { |c| -c["count"] }
    end
  end
end
