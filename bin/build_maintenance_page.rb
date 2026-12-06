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
      /* Match davaz.css body: 9pt Verdana, black on white. */
      body {
        font:             9pt Verdana, Geneva, Arial, Helvetica, sans-serif;
        color:            black;
        margin:           0;
        padding:          0;
        min-width:        360px;
        background-color: white;
      }
      img { border: 0; }

      header.banner {
        padding: 18px 20px 16px;
        text-align: center;
      }
      header.banner h1 {
        margin: 0;
        font: bold 24pt Verdana, Geneva, Arial, Helvetica, sans-serif;
        letter-spacing: 0.01em;
      }
      header.banner h1 .red  { color: #CC0000; }
      header.banner h1 .blue { color: #0000CC; }
      header.banner p {
        margin: 6px 0 0;
        font: 9pt Verdana, Geneva, Arial, Helvetica, sans-serif;
        color: black;
      }
      header.banner p .dot {
        display: inline-block; width: 7px; height: 7px; margin-right: 6px;
        background: #CC0000; vertical-align: middle;
        animation: pulse 1.4s ease-in-out infinite;
      }
      @keyframes pulse { 0%,100%{opacity:0.25} 50%{opacity:1} }

      main { padding: 10px 20px 40px; max-width: 1400px; margin: 0 auto; }

      section.row { margin: 24px 0; }
      section.row h2 {
        font: bold 10pt Arial, Helvetica, sans-serif;
        color: #CC0000;
        margin: 0 0 10px;
      }
      section.row h2 .count {
        color: black; font-weight: normal; margin-left: 6px;
      }

      .grid {
        display: grid;
        grid-template-columns: repeat(auto-fill, minmax(180px, 1fr));
        gap: 8px;
      }
      .tile {
        display: block;
        background: #eee;
        aspect-ratio: 16 / 9;
        overflow: hidden;
      }
      .tile img {
        width: 100%; height: 100%; object-fit: cover; display: block;
      }
      a.tile:link, a.tile:visited, a.tile:hover { text-decoration: none; }

      /* Invisible marker at the end of each grid; IntersectionObserver
         watches it to append the next batch. */
      .sentinel { grid-column: 1 / -1; height: 1px; }

      footer {
        margin: 40px auto 20px; text-align: center;
        font: 9pt Verdana, Geneva, Arial, Helvetica, sans-serif;
        color: black;
      }
      footer .ts { color: #888; font-size: 8pt; margin-top: 4px; }

      @media (max-width: 480px) {
        .grid { grid-template-columns: repeat(auto-fill, minmax(140px, 1fr)); gap: 5px; }
        main   { padding: 6px 10px 24px; }
        header.banner h1 { font-size: 18pt; }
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

          // IntersectionObserver only fires on transitions. After inserting
          // tiles the sentinel is still "intersecting" (within rootMargin),
          // so it never re-fires. Workaround: unobserve, mutate, re-observe
          // on the next frame -- that yields a fresh initial callback and
          // chains until the sentinel falls outside rootMargin.
          var observer = new IntersectionObserver(function (entries, obs) {
            entries.forEach(function (e) {
              if (!e.isIntersecting) return;
              obs.unobserve(sentinel);
              var batch = pool.splice(0, BATCH);
              batch.forEach(function (v) {
                grid.insertBefore(makeTile(v), sentinel);
              });
              if (pool.length === 0) {
                obs.disconnect();
                sentinel.remove();
              } else {
                requestAnimationFrame(function () { obs.observe(sentinel); });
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
