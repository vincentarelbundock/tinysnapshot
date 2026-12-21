#import "/.calepin/calepin.typ" as calepin
#show: calepin.document
#calepin.setup(eval: false, echo: true)
#set document(title: [tinysnapshot for R])
#metadata((
  layout: "layouts/site-landing.html",
  title: "Home",
  summary: "Check plots and printed output with tinytest, or compare package versions using tinytest and testthat.",
)) <website-metadata>

#calepin.elements.target(
  html: () => html.elem("section", attrs: (class: "landing-hero"))[
    #html.elem("h1", attrs: (style: "display:flex;align-items:center;justify-content:center;gap:.28em;font-size:clamp(1.65rem,7vw,3.3rem);letter-spacing:-.05em;margin:0;"))[
      #html.elem("img", attrs: (src: calepin.url("/assets/mark.svg"), alt: "", style: "width:1em;height:1em"))[]
      tinysnapshot
    ]
    #html.elem("h2")[Snapshot and differential testing for R]
    #html.elem("p", attrs: (class: "landing-hero-copy"))[
      Save a plot or a printout as a reference. When your code changes,
      see exactly which pixels or lines changed.
    ]
    #html.elem("div", attrs: (class: "landing-command-row"))[
      #html.elem("code", "install.packages(\"tinysnapshot\")")
    ]
    #html.elem("p", attrs: (style: "margin:1em 0 0;text-wrap:balance"))[
      #link("articles/plots.html")[Plots] · #link("articles/print.html")[Print] ·
      #link("articles/differential.html")[Package versions] · #link("articles/ci.html")[Reproducibility] ·
      #link("reference/index.html")[Reference]
    ]
  ],
  paged: () => [= tinysnapshot for R],
)

#image("/assets/review.png", alt: "Three scatterplots showing the reference, the new plot with a fitted line, and the changed pixels highlighted in red.")

The #link("articles/plots.html")[plot review] shows the saved plot on the left,
the current plot in the middle, and the difference on the right. Here the
points stayed put, but a fitted line appeared.

= Your first snapshot

Save this test in `inst/tinytest/test-cars.R` in an R package.

```r
library(tinytest)
using("tinysnapshot")

expect_snapshot_print(head(mtcars, 3), label = "first-cars")
```

Run it from the package root.

```r
tinytest::run_test_file("inst/tinytest/test-cars.R")
```

The first run fails because there is no reference yet. Inspect
`inst/tinytest/_tinysnapshot/first-cars.txt`, then run the test again.
If the output matches, commit the reference alongside the test.

= Guides

- #link("articles/plots.html")[Plot snapshots] for base R and ggplot2
- #link("articles/print.html")[Printed output] and line-by-line differences
- #link("articles/differential.html")[Differential testing] with tinytest or testthat
- #link("articles/functions.html")[Compare functions] using existing tests
- #link("articles/ci.html")[Reproducible plots] on CI and CRAN

= Development version

Install from GitHub to try experimental features such as
#link("reference/differential_packages.html")[`differential_packages()`].

```r
remotes::install_github("vincentarelbundock/tinysnapshot")
```
