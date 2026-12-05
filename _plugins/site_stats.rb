# frozen_string_literal: true

# Build-time "By the numbers" stats for the /me/ page. Counts what is already
# published (photos, countries, places, sketches, projects, Substack articles,
# GitHub contributions) and exposes it as site.data["stats"], a list of
# { "value", "label", "url" } hashes. Recomputed every build, so it never goes
# stale. A stat whose source is missing (no github.json, no Substack posts) is
# left out rather than shown as zero.

module Jekyll
  class SiteStatsGenerator < Generator
    safe true
    priority :low

    def generate(site)
      galleries = site.collections["galleries"]&.docs || []
      photos = galleries.select { |d| d.data["bucket"] == "photography" }
      sketches = galleries.select { |d| d.data["bucket"] == "art" }
      locations = photos.map { |d| d.data["location"].to_s.strip }.reject(&:empty?).uniq

      stats = [
        stat(photos.size, "photos published", "/photography/"),
        stat(countries(locations).size, "countries photographed", "/photography/"),
        stat(locations.size, "places photographed", "/photography/"),
        stat(sketches.size, "sketches and drawings", "/art/"),
        stat(site.collections["projects"]&.docs&.size, "engineering projects", "/projects/"),
        stat(site.data.dig("substack", "posts")&.size, "articles written", "/blog/"),
        stat(site.data.dig("github", "total_contributions"), "GitHub contributions this year",
             site.data.dig("github", "profile_url"))
      ]
      site.data["stats"] = stats.compact
    end

    private

    def stat(value, label, url)
      return nil if value.nil? || value.to_i <= 0

      { "value" => value.to_i, "label" => label, "url" => url }
    end

    def countries(locations)
      locations.map { |loc| Places.country(loc) }.uniq
    end
  end
end
