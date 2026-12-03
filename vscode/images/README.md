# Extension images

`icon.png` is **the Opal logo** - the same image the repository README shows
("Opal logo by Elia Schito"), fetched from the URL that README publishes:

```sh
curl -o vscode/images/icon.png "https://secure.gravatar.com/avatar/88298620949a6534d403da2e356c9339?s=420"
```

It is a 420x420 PNG (RGBA), which satisfies the Marketplace rule for the manifest
`icon` field: a relative PNG of at least 128x128px, not an SVG. The extension
deliberately ships no other artwork: no separate logo, no banner image, no
product icons - the Marketplace banner is a background colour
(`galleryBanner` in `package.json`) plus this logo, and the README header uses
the same upstream URL the repository README uses.

Replace it by re-fetching the upstream logo (and keep the attribution), never by
drawing a new one.
