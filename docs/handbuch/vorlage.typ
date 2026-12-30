// Layout and helpers of the handbook.

#import "@preview/fletcher:0.5.8" as fletcher: diagram, node, edge
#import "@preview/cetz:0.4.2"

// One colour per kind of traffic or clock, used in all diagrams.
#let farbe = (
  ptp: rgb("#c05621"),     // PTP, time
  rtp: rgb("#2b6cb0"),     // RTP, audio
  sap: rgb("#718096"),     // SAP/SDP, announcements
  usb: rgb("#2f855a"),     // USB, local audio
  quarz: rgb("#805ad5"),   // clock domain of the BBB crystal
  akzent: rgb("#1a365d"),  // headings
  hinter: rgb("#f4f6f8"),  // background of code and boxes
)

// Light fills for diagram nodes.
#let hell(c) = c.lighten(85%)

#let handbuch(titel: "", untertitel: "", autor: "", datum: "", body) = {
  set document(title: titel, author: autor)
  set text(font: "Libertinus Serif", size: 11pt, lang: "de", region: "DE")
  set par(justify: true, leading: 0.62em, spacing: 1.0em)
  set heading(numbering: "1.1")
  // References to chapters read "Kapitel 3", to sections "Abschnitt 3.2".
  show heading.where(level: 1): set heading(supplement: [Kapitel])

  show heading: set text(font: "Ubuntu Sans", fill: farbe.akzent, weight: "medium")
  show heading.where(level: 1): it => {
    pagebreak(weak: true)
    v(1.5cm)
    if it.numbering != none {
      text(size: 13pt, fill: farbe.akzent.lighten(30%))[Kapitel #counter(heading).display()]
      v(0.2cm)
    }
    text(size: 24pt, it.body)
    v(0.8cm)
  }
  show heading.where(level: 2): set text(size: 14pt)
  show heading.where(level: 2): set block(above: 1.6em, below: 0.8em)
  show heading.where(level: 3): set text(size: 11.5pt)

  show raw: set text(font: "DejaVu Sans Mono", size: 8.5pt)
  show raw.where(block: true): block.with(fill: farbe.hinter, inset: 8pt, radius: 3pt, width: 100%)

  set table(stroke: 0.5pt + luma(190), inset: (x: 6pt, y: 5pt), align: left)
  show table: set par(justify: false)
  show table: set text(size: 9.5pt)
  show table.cell.where(y: 0): set text(weight: "bold")
  show figure.caption: set text(size: 9.5pt)
  show figure: set block(breakable: false)
  show figure: set par(justify: false)

  // Title page.
  set page(paper: "a4", margin: (x: 2.3cm, y: 2.6cm))
  align(center + horizon)[
    #text(font: "Ubuntu Sans", size: 30pt, fill: farbe.akzent, weight: "medium", titel)
    #v(0.4cm)
    #text(font: "Ubuntu Sans", size: 15pt, fill: farbe.akzent.lighten(25%), untertitel)
    #v(2cm)
    #text(size: 12pt)[#autor \ #datum]
  ]
  pagebreak()

  set page(
    numbering: "1",
    header: context {
      let here-page = here().page()
      let starts = query(heading.where(level: 1)).filter(h => h.location().page() == here-page)
      if starts.len() == 0 {
        let before = query(heading.where(level: 1).before(here()))
        if before.len() > 0 {
          set text(size: 9pt, fill: luma(110), font: "Ubuntu Sans")
          [#titel #h(1fr) #before.last().body]
          v(-0.5em)
          line(length: 100%, stroke: 0.4pt + luma(190))
        }
      }
    },
  )
  counter(page).update(1)
  outline(title: [Inhalt], depth: 2, indent: auto)
  body
}

// Key point, highlighted.
#let merke(body) = block(
  fill: rgb("#ebf4ff"),
  stroke: (left: 3pt + farbe.rtp),
  inset: (x: 10pt, y: 8pt),
  width: 100%,
  breakable: false,
)[*Merke:* #body]

// Where a statement comes from: file, kernel function, standard.
#let quelle(body) = block(above: 0.4em)[#text(size: 9pt, fill: luma(80))[Quelle: #body]]

// A design decision with its reasons.
#let entscheidung(titel, lage: [], optionen: [], wahl: [], beleg: []) = block(
  stroke: 0.6pt + farbe.akzent.lighten(40%),
  radius: 3pt,
  inset: 9pt,
  width: 100%,
  breakable: false,
)[
  #text(font: "Ubuntu Sans", weight: "medium", fill: farbe.akzent)[Entscheidung: #titel]
  #set text(size: 10pt)
  #grid(
    columns: (2.6cm, 1fr),
    row-gutter: 0.55em,
    column-gutter: 0.6em,
    [*Ausgangslage*], lage,
    [*Möglichkeiten*], optionen,
    [*Wahl*], wahl,
    [*Beleg*], beleg,
  )
]

// Questions at the end of a chapter, with a pointer to the answers
// (section <antworten-N> in the chapter with the answers).
#let fragen(..items) = {
  heading(level: 2, numbering: none, outlined: false)[Verständnisfragen]
  enum(..items)
  context {
    let ziel = label("antworten-" + str(counter(heading).get().first()))
    if query(ziel).len() > 0 {
      block(above: 0.8em, text(size: 9pt, fill: luma(80))[Antworten in #ref(ziel).])
    }
  }
}

// Small label inside diagrams.
#let klein(body) = text(size: 8pt, body)
