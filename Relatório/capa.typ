// Capa igual à do TP1 (posições e tamanhos medidos no PDF do TP1, em pontos).
#let capa(titulo, subtitulo, autores) = page(
  paper: "a4",
  margin: 0pt,
  header: none,
  footer: none,
  numbering: none,
)[
  #set text(font: ("Arial", "Liberation Sans"), lang: "pt", region: "pt",
            top-edge: "cap-height", bottom-edge: "baseline")
  #place(top + left, dx: 110pt, dy: 154pt, image("figuras/uminho.png", width: 375pt))
  #place(top + center, dy: 425pt, block(width: 100%, {
    set align(center)
    set par(leading: 13.1pt, spacing: 0pt)
    text(18pt, weight: "bold")[#titulo \ #subtitulo]
  }))
  #place(top + center, dy: 496pt, block(width: 100%, {
    set align(center)
    set par(leading: 9.3pt, spacing: 0pt)
    text(14pt)[Trabalho realizado por: \ #autores.join(linebreak())]
  }))
]
