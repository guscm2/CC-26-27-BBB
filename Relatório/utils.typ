// Caixa amarela para marcar o que ainda falta escrever. Apagar antes da entrega:
// `grep -rn "por-fazer" Relatório/` tem de ficar vazio.
#let por-fazer(corpo) = block(
  fill: rgb("#fff3cd"), stroke: 0.5pt + rgb("#e0b000"), inset: 6pt, radius: 2pt, width: 100%,
  text(size: 8pt)[*Por fazer.* #corpo],
)

// Tabela ao estilo LNCS: só linhas horizontais (topo, fim do cabeçalho e fundo).
#let tabela(colunas, cabecalho, ..celulas) = table(
  columns: colunas,
  stroke: none,
  align: left + top,
  inset: (x: 3pt, y: 2.2pt),
  table.hline(stroke: 0.8pt),
  table.header(..cabecalho.map(c => text(weight: "bold", c))),
  table.hline(stroke: 0.5pt),
  ..celulas,
  table.hline(stroke: 0.8pt),
)
