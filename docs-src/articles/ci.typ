#import "/.calepin/calepin.typ" as calepin
#show: calepin.document
#calepin.setup(eval: false, echo: true)
#set document(title: [Reproducible plots])
#metadata((title: "Reproducible plots", summary: "Control graphics devices, fonts and operating systems on CI and CRAN.")) <website-metadata>
#title()

Identical plotting code can produce different pixels across graphics devices,
operating systems, and font installations. Choose a reference environment
before generating the snapshots you plan to commit.

= Fix the device and fonts

Install `svglite`, `rsvg` and `fontquiver` on the machine that generates
the reference and on the CI runner. Put the settings before your plot tests.

```r
options(
    tinysnapshot_device = "svglite",
    tinysnapshot_width = 7,
    tinysnapshot_height = 7,
    tinysnapshot_os = "Linux",
    tinysnapshot_device_args = list(
        user_fonts = fontquiver::font_families("Liberation")
    )
)
```

Use the operating system name from `Sys.info()[["sysname"]]`. Dimensions
are in inches for SVG devices and pixels for `png` and `ragg`.

= Check which tests run

By default, plot expectations skip noninteractive sessions unless
`NOT_CRAN` or `R_COVR` is set to `"true"`. Set `NOT_CRAN=true` in the
CI job where you intend to run visual tests. Check the skip messages if
a test finishes without producing a reference.

= Investigate small differences

With the default absolute error metric, `tol` controls how many pixels can
differ. Its scale depends on the ImageMagick version reported by
`magick::magick_config()$version`. Recent releases of ImageMagick 7 report the
share of pixels that differ, between 0 and 1. ImageMagick 6, common on Linux,
reports the number of pixels. A tolerance of 200 allows 200 different pixels
with ImageMagick 6, but accepts any plot when distances are shares.

Inspect the review image before increasing it. A small
change in a plotted point can be meaningful even if most pixels match.

For the full set of options, see
#link("../reference/expect_snapshot_plot.html")[`expect_snapshot_plot()`].
