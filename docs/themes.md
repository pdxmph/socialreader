# Writing a SocialReader theme

A theme is one CSS file. SocialReader loads its own `base.css` (layout only), then your theme, then one line that sets the
reader's font size. Add a theme from its URL in the appearance sheet; the CSS is fetched once and stored on the device.

## Rules (enforced when you add a theme)

- At most 100 KB.
- No `@import`.
- No `url(` except `url(data:...)`. Fonts and images may be data URIs; nothing may load from the network.
  `image-set()`, `src()` and `element()` are refused too.
- Nothing that could close the `<style>` element (`</`), and no `<!--`.
- The page has no JavaScript and a Content-Security-Policy that blocks every load except `socialreader-img:` images
  (and `data:` images and fonts). Rules that break these are refused, not ignored.

The check looks through comments and CSS escapes, so `\75rl(` is the same as `url(`.

## Custom properties

Define these on `:root`. `base.css` reads them; use them in your own rules too.

| Property | Meaning |
| --- | --- |
| `--bg` | page background |
| `--fg` | body text |
| `--muted` | secondary text: bylines, dates, hints, labels |
| `--accent` | links and buttons |
| `--rule` | hairlines and borders |
| `--font-body` | body font stack |
| `--font-heading` | heading font stack |
| `--font-mono` | code font stack |
| `--measure` | maximum width of the text column (a length, e.g. `38rem`) |
| `--leading` | body line height (a number, e.g. `1.7`) |

Use system font stacks, or a data-URI `@font-face`. Give both light and dark values: put the light ones on `:root`, then
override them in `@media (prefers-color-scheme: dark) { :root { ... } }`. Aim for WCAG AA (4.5:1) for body and muted text
in both. The bundled themes are all above 5:1.

The reader's font-size control sets `html { font-size: calc(100% * scale) }` after your theme, so size things in `rem` or
`em` and the control keeps working.

## Structure and classes

Reading page:

```html
<article class="page reading">
  <header class="page-header"><h1>Title</h1><p class="byline">Author · <time>Date</time></p></header>
  <figure class="hero"><img></figure>                 <!-- only when the post names an image -->
  <div class="body"> ...the post: p, h2, h3, ul, ol, blockquote, pre, code, table, hr, img, a... </div>
  <nav class="pager"><a class="prev">Previous</a><a class="next">Next</a></nav>
  <footer class="footer-source"><span class="source">Markdown from the site</span> · <a class="open-safari">Open in Safari</a></footer>
</article>
```

The footer says "Markdown from the site", "Reader view of a web page" or "From the feed".

Person page:

```html
<main class="page person">
  <header class="person-header">
    <h1>Name</h1><p class="summary"></p><p class="site-link"><a></a></p>
    <ul class="files"><li class="file on">...</li><li class="file off">...</li></ul>  <!-- about.md, following.opml, contact.vcf -->
  </header>
  <p class="notice">Couldn't reach this site just now.</p>                         <!-- only when unreachable -->
  <section class="section about"><h2>About</h2><div class="body">...</div></section>
  <section class="section posts"><h2>Posts</h2>
    <ul class="post-list"><li class="post-row"><a class="post-link">
      <span class="post-title"></span><time class="post-date"></time><span class="post-summary"></span></a></li></ul></section>
  <section class="section follows"><h2>Follows</h2>
    <h3 class="group-heading">Folder</h3>
    <div class="follow-list"><div class="follow-row"><a class="follow-name"></a><a class="follow-button">Follow</a></div></div></section>
  <section class="section contact"><h2>Contact</h2>
    <div class="contact-list"><div class="contact-row"><span class="contact-label"></span><span class="contact-value"></span></div></div></section>
  <div class="hints"><p class="hint">They haven't published about.md.</p></div>
</main>
```

Sections a person doesn't publish are left out. `.file.on` and `.file.off` mark which files they publish. A Follow button
carries `.following` (and reads "Following") when you already follow that person. `.visually-hidden` is defined in
`base.css`. The contract classes are `.page .page-header .byline .footer-source .person-header .files .file.on .file.off
.section .post-row .follow-row`; the rest above are there for finer styling and may be ignored.

Link `href`s on the page use the `socialreader-action:` scheme (follow, unfollow, read, safari). The app intercepts them;
don't style or rely on them.

## A minimal theme

```css
:root {
  --bg: #ffffff;
  --fg: #1b1b1b;
  --muted: #5a5a5a;
  --accent: #0b57d0;
  --rule: #dddddd;
  --font-body: system-ui, sans-serif;
  --font-heading: system-ui, sans-serif;
  --font-mono: ui-monospace, monospace;
  --measure: 40rem;
  --leading: 1.6;
}
@media (prefers-color-scheme: dark) {
  :root {
    --bg: #111111;
    --fg: #e8e8e8;
    --muted: #a0a0a0;
    --accent: #8ab4f8;
    --rule: #333333;
  }
}
```

That is a complete, readable theme: `base.css` does the layout. Add rules for character, for example
`.page-header h1 { font-size: 2rem; }` or `.file.off { opacity: .6; }`.

## Bundled themes

Paper (a serif newsprint look on warm off-white), Quiet (a calm sans with generous whitespace; the default), Mono
(monospace throughout) and Book (a serif with wide leading and a narrow measure). Their sources are in
`Sources/ReaderCore/Resources/themes/`.
