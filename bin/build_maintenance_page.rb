#!/usr/bin/env ruby

# Generate doc/maintenance.html -- the static "software update" page Apache
# serves whenever the Rack backend on :9292 is down (502/503/504).
#
# The page is a frozen snapshot of the davaz.com homepage: Movies / Shorts /
# Clips, each a shuffled grid of YouTube thumbnails. Thumbnails are fetched
# live from YouTube's CDN (no API quota) and link to youtube.com, so the page
# keeps working even if davaz.com, its DB, and its Ruby app are all down.
#
# Infinite scroll: the first INITIAL_RENDER tiles of each section are in the
# HTML; the rest are embedded as a JS payload and appended on scroll via
# IntersectionObserver. ALL videos are reachable by scrolling.
#
# Re-run whenever the video catalogue changes -- the page is static, so new
# videos don't show up until you regenerate it.
#
# Usage:
#   bundle exec ruby bin/build_maintenance_page.rb                 # all videos
#   bundle exec ruby bin/build_maintenance_page.rb --no-shuffle    # DB order

$: << File.expand_path('../src', File.dirname(__FILE__))

require 'json'
require 'util/config'
require 'util/db_manager'

INITIAL_RENDER = 10   # tiles per section rendered as HTML (visible immediately)
BATCH_SIZE     = 10   # tiles appended per infinite-scroll trigger

SHUFFLE  = !ARGV.include?('--no-shuffle')
OUT_PATH = File.expand_path('../doc/maintenance.html', __dir__)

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
    by_group['CLI'] << { t: v.title.to_s, l: clip_url(clip_id), i: thumb_url(source) }
  else
    vid = extract_youtube_id(v.url) or next
    by_group[v.artgroup_id] << { t: v.title.to_s, l: watch_url(vid), i: thumb_url(vid) }
  end
end

by_group.each_value { |arr| arr.shuffle! } if SHUFFLE

puts "MOV: #{by_group['MOV'].size}, SHO: #{by_group['SHO'].size}, CLI: #{by_group['CLI'].size}"

def esc(s)
  s.to_s.gsub('&', '&amp;').gsub('<', '&lt;').gsub('>', '&gt;').gsub('"', '&quot;')
end

# Safely embed JSON inside a <script> tag: escape </script> and line/para
# separators (U+2028/U+2029) that would otherwise break the JS parser.
def js_safe_json(obj)
  JSON.dump(obj)
      .gsub('</', '<\\/')
      .gsub(" ", '\\u2028')
      .gsub(" ", '\\u2029')
end

def render_section(title, key, items)
  return '' if items.empty?

  initial = items.first(INITIAL_RENDER)
  tiles = initial.map do |item|
    <<~HTML
      <a class="tile" href="#{esc(item[:l])}" target="_blank" rel="noopener" title="#{esc(item[:t])}">
        <img loading="lazy" src="#{esc(item[:i])}" alt="#{esc(item[:t])}">
      </a>
    HTML
  end.join

  <<~HTML
    <section class="row" data-key="#{key}">
      <h2>#{esc(title)} <span class="count">(#{items.size})</span></h2>
      <div class="grid">#{tiles}<div class="sentinel"></div></div>
    </section>
  HTML
end

sections_html = [
  render_section('Movies', 'mov', by_group['MOV']),
  render_section('Shorts', 'sho', by_group['SHO']),
  render_section('Clips',  'cli', by_group['CLI']),
].join

rest_payload = {
  'mov' => by_group['MOV'].drop(INITIAL_RENDER),
  'sho' => by_group['SHO'].drop(INITIAL_RENDER),
  'cli' => by_group['CLI'].drop(INITIAL_RENDER),
}

generated_at = Time.now.utc.strftime('%Y-%m-%d %H:%M UTC')

html = <<~HTML
  <!DOCTYPE html>
  <html lang="en">
  <head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <meta name="robots" content="noindex, nofollow">
    <title>davaz.com &mdash; software update</title>
    <style>
      :root { color-scheme: dark; }
      * { box-sizing: border-box; }
      html, body { margin: 0; padding: 0; background: #000; color: #eee;
        font-family: Verdana, Geneva, Arial, Helvetica, sans-serif;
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
        font-size: 0.72rem; font-weight: bold;
        letter-spacing: 0.25em; text-transform: uppercase;
        color: #888; margin: 0 0 0.9rem;
      }
      section.row h2 .count {
        color: #444; font-weight: normal; letter-spacing: 0.1em; margin-left: 0.4em;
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
      /* Invisible marker at the end of each grid; IntersectionObserver
         watches it to append the next batch. */
      .sentinel {
        grid-column: 1 / -1;
        height: 1px;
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
      <p><span class="dot"></span>Site is updating &mdash; back soon. Scroll for more videos.</p>
    </header>
    <main>
      #{sections_html.strip}
    </main>
    <footer>
      &mdash; Juerg Da Vaz &mdash;
      <div class="ts">snapshot: #{generated_at}</div>
    </footer>

    <script>
      (function () {
        var REST  = #{js_safe_json(rest_payload)};
        var BATCH = #{BATCH_SIZE};

        function makeTile(v) {
          var a = document.createElement('a');
          a.className = 'tile';
          a.href = v.l;
          a.target = '_blank';
          a.rel = 'noopener';
          a.title = v.t;
          var img = document.createElement('img');
          img.loading = 'lazy';
          img.src = v.i;
          img.alt = v.t;
          a.appendChild(img);
          return a;
        }

        document.querySelectorAll('section.row').forEach(function (section) {
          var key = section.dataset.key;
          var grid = section.querySelector('.grid');
          var sentinel = section.querySelector('.sentinel');
          var pool = REST[key] || [];
          if (!sentinel) return;
          if (!pool.length) { sentinel.remove(); return; }

          var observer = new IntersectionObserver(function (entries) {
            entries.forEach(function (e) {
              if (!e.isIntersecting) return;
              var batch = pool.splice(0, BATCH);
              batch.forEach(function (v) {
                grid.insertBefore(makeTile(v), sentinel);
              });
              if (pool.length === 0) {
                observer.disconnect();
                sentinel.remove();
              }
            });
          }, { rootMargin: '600px 0px' });

          observer.observe(sentinel);
        });

        // Backend probe: every 30 s, if the tab is hidden (user is not
        // actively scrolling the maintenance page), HEAD / and reload on 2xx.
        // Keeps scroll position intact when the user is reading, but gets
        // them back to the real site transparently in the background.
        setInterval(function () {
          if (!document.hidden) return;
          fetch('/', { method: 'HEAD', cache: 'no-store' })
            .then(function (r) { if (r.ok) location.reload(); })
            .catch(function () {});
        }, 30000);
      })();
    </script>
  </body>
  </html>
HTML

File.write(OUT_PATH, html)
puts "Wrote #{OUT_PATH} (#{File.size(OUT_PATH)} bytes)"
