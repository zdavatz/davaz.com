#!/usr/bin/env ruby

# Generate doc/maintenance.html -- the static "software update" page Apache
# serves whenever the Rack backend on :9292 is down (502/503/504).
#
# The page is a frozen snapshot of the davaz.com homepage: Movies / Shorts /
# Clips, each a shuffled grid of YouTube thumbnails. Thumbnails are fetched
# live from YouTube's CDN (no API quota) and link to youtube.com, so the page
# keeps working even if davaz.com, its DB, and its Ruby app are all down.
#
# Re-run whenever the video catalogue changes -- the page is static, so new
# videos don't show up until you regenerate it.
#
# Usage:
#   bundle exec ruby bin/build_maintenance_page.rb                 # defaults
#   bundle exec ruby bin/build_maintenance_page.rb --per-section 15
#   bundle exec ruby bin/build_maintenance_page.rb --no-shuffle    # DB order

$: << File.expand_path('../src', File.dirname(__FILE__))

require 'json'
require 'util/config'
require 'util/db_manager'

per_section_arg = ARGV.include?('--per-section') ? ARGV[ARGV.index('--per-section') + 1].to_i : 0
PER_SECTION = per_section_arg.positive? ? per_section_arg : 12
SHUFFLE     = !ARGV.include?('--no-shuffle')
OUT_PATH    = File.expand_path('../doc/maintenance.html', __dir__)

CLIPS_JSON = File.expand_path('../json/clips.json', __dir__)
CLIP_SOURCE = begin
  JSON.parse(File.read(CLIPS_JSON, encoding: 'utf-8'))
      .each_with_object({}) { |c, h| h[c['clip_id']] = c['source_video_id'] }
rescue Errno::ENOENT
  {}
end

def extract_youtube_id(url)
  case url
  when %r{youtube\.com/watch\?v=([^&]+)}        then $1
  when %r{youtu\.be/([^?&/]+)}                  then $1
  when %r{youtube\.com/shorts/([^?&/]+)}        then $1
  when %r{youtube\.com/embed/([^?&/]+)}         then $1
  when %r{youtube\.com/clip/([^?&/]+)}          then $1  # clip id (not a video id!)
  end
end

def thumb_url(video_id)
  "https://img.youtube.com/vi/#{video_id}/hqdefault.jpg"
end

def watch_url(video_id)
  "https://www.youtube.com/watch?v=#{video_id}"
end

def clip_url(clip_id)
  "https://www.youtube.com/clip/#{clip_id}"
end

db = DaVaz::Util::DbManager.new
all = db.load_youtube_video_ids

by_group = { 'MOV' => [], 'SHO' => [], 'CLI' => [] }
all.each do |v|
  next unless by_group.key?(v.artgroup_id)

  if v.artgroup_id == 'CLI'
    clip_id = extract_youtube_id(v.url) or next
    source  = CLIP_SOURCE[clip_id] or next  # need source video for thumbnail
    by_group['CLI'] << { thumb: thumb_url(source), link: clip_url(clip_id), title: v.title.to_s }
  else
    vid = extract_youtube_id(v.url) or next
    by_group[v.artgroup_id] << { thumb: thumb_url(vid), link: watch_url(vid), title: v.title.to_s }
  end
end

by_group.each_value { |arr| arr.shuffle! } if SHUFFLE
by_group.each { |k, arr| by_group[k] = arr.first(PER_SECTION) }

puts "MOV: #{by_group['MOV'].size}, SHO: #{by_group['SHO'].size}, CLI: #{by_group['CLI'].size}"

def esc(s)
  s.to_s.gsub('&', '&amp;').gsub('<', '&lt;').gsub('>', '&gt;').gsub('"', '&quot;')
end

def render_section(title, items)
  return '' if items.empty?

  tiles = items.map do |item|
    <<~HTML
      <a class="tile" href="#{esc(item[:link])}" target="_blank" rel="noopener" title="#{esc(item[:title])}">
        <img loading="lazy" src="#{esc(item[:thumb])}" alt="#{esc(item[:title])}">
      </a>
    HTML
  end.join

  <<~HTML
    <section class="row">
      <h2>#{esc(title)}</h2>
      <div class="grid">#{tiles}</div>
    </section>
  HTML
end

sections_html = [
  render_section('Movies', by_group['MOV']),
  render_section('Shorts', by_group['SHO']),
  render_section('Clips',  by_group['CLI']),
].join

generated_at = Time.now.utc.strftime('%Y-%m-%d %H:%M UTC')

html = <<~HTML
  <!DOCTYPE html>
  <html lang="en">
  <head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <meta name="robots" content="noindex, nofollow">
    <meta http-equiv="refresh" content="60">
    <title>davaz.com &mdash; software update</title>
    <style>
      :root { color-scheme: dark; }
      * { box-sizing: border-box; }
      html, body { margin: 0; padding: 0; background: #000; color: #eee;
        font-family: Georgia, "Times New Roman", serif;
        -webkit-font-smoothing: antialiased; }
      header.banner {
        position: sticky; top: 0; z-index: 10;
        background: linear-gradient(180deg, rgba(0,0,0,0.95), rgba(0,0,0,0.75));
        backdrop-filter: blur(6px);
        padding: 1.2rem 1rem 1rem;
        text-align: center; border-bottom: 1px solid #222;
      }
      header.banner h1 {
        margin: 0; font-size: clamp(1.4rem, 3.5vw, 2rem); font-weight: normal;
        letter-spacing: 0.02em;
      }
      header.banner h1 .red  { color: #CC0000; }
      header.banner h1 .blue { color: #4b8cff; }
      header.banner p {
        margin: 0.3em 0 0; font-size: 0.95rem; color: #bbb;
      }
      header.banner p .dot {
        display: inline-block; width: 8px; height: 8px; margin-right: 6px;
        border-radius: 50%; background: #CC0000; vertical-align: middle;
        animation: pulse 1.4s ease-in-out infinite;
      }
      @keyframes pulse { 0%,100%{opacity:0.3} 50%{opacity:1} }

      main { padding: 1.5rem 1rem 3rem; max-width: 1400px; margin: 0 auto; }
      section.row { margin: 1.8rem 0; }
      section.row h2 {
        font-family: Helvetica, Arial, sans-serif;
        font-size: 0.75rem; font-weight: bold;
        letter-spacing: 0.25em; text-transform: uppercase;
        color: #888; margin: 0 0 0.9rem;
      }
      .grid {
        display: grid;
        grid-template-columns: repeat(auto-fill, minmax(180px, 1fr));
        gap: 10px;
      }
      .tile {
        display: block; position: relative; overflow: hidden;
        background: #111; aspect-ratio: 16 / 9;
        border-radius: 3px;
        transition: transform 0.2s, box-shadow 0.2s;
      }
      .tile:hover {
        transform: translateY(-2px);
        box-shadow: 0 6px 14px rgba(204, 0, 0, 0.4);
      }
      .tile img {
        width: 100%; height: 100%; object-fit: cover; display: block;
      }

      footer {
        margin: 3rem auto 1.5rem; text-align: center;
        font-size: 0.75rem; color: #555;
        letter-spacing: 0.12em; text-transform: uppercase;
      }
      footer .ts { color: #333; font-size: 0.7rem; margin-top: 0.4rem; }

      @media (max-width: 480px) {
        .grid { grid-template-columns: repeat(auto-fill, minmax(140px, 1fr)); gap: 6px; }
        header.banner { padding: 0.9rem 0.6rem 0.8rem; }
        main { padding: 1rem 0.6rem 2rem; }
      }
    </style>
  </head>
  <body>
    <header class="banner">
      <h1><span class="red">da</span>vaz<span class="blue">.com</span></h1>
      <p><span class="dot"></span>Site is updating &mdash; back in a few minutes. This page reloads every 60 s.</p>
    </header>
    <main>
      #{sections_html.strip}
    </main>
    <footer>
      &mdash; Juerg Da Vaz &mdash;
      <div class="ts">snapshot: #{generated_at}</div>
    </footer>
  </body>
  </html>
HTML

File.write(OUT_PATH, html)
puts "Wrote #{OUT_PATH} (#{File.size(OUT_PATH)} bytes)"
