// Relatório do TP2 — Comunicações por Computador 2026/27 (formato LNCS, enunciado §8.2).
// Compilar a partir da raiz do projeto:
//   typst compile Relatório/main.typ Relatório/relatorio.pdf   (uma vez)
//   typst watch   Relatório/main.typ Relatório/relatorio.pdf   (recompila a cada gravação)
// Na entrega, o relatorio.pdf vai para a raiz do arquivo .zip (enunciado §8.1).

#import "@preview/fine-lncs:0.6.5": lncs
#import "capa.typ": capa

#capa(
  [Comunicação por Computadores - TP2],
  [Sistema de Vigilância e Alerta Ambiental],
  (
    [Cristiano Afonso Lima Gomes a111836],
    [Gustavo Calisto Martins a111656],
    [André Brites de Almeida a112031],
  ),
)
// Índice, numa página própria entre a capa e o artigo, sem cabeçalho nem número.
#page(
  paper: "a4",
  margin: (left: 44mm, right: 44mm, top: 50mm, bottom: 54mm),
  header: none,
  footer: none,
  numbering: none,
)[
  #set text(font: "New Computer Modern", size: 10pt, lang: "pt", region: "PT")
  #set par(justify: false)
  #text(14pt, weight: "bold")[Índice]
  #v(8mm)
  // Secções a negrito, com um pouco de espaço antes; subsecções indentadas.
  #show outline.entry.where(level: 1): it => {
    v(0.9em, weak: true)
    strong(it)
  }
  #outline(title: none, depth: 2, indent: n => n * 1.8em)
]

// A página a seguir ao índice é a página 1 do artigo.
#counter(page).update(1)

// Sem autores, o modelo escreve "No Author Given" e "No Institute Given"; escondem-se.
#show "No Author Given": none
#show "No Institute Given": none

#show: lncs.with(
  title: [Sistema de Vigilância e Alerta Ambiental: publicação/subscrição sobre TCP e UDP],
  running-title: [Sistema de Vigilância e Alerta Ambiental],
  // Sem nomes no cabeçalho das páginas pares (o modelo poria "C. Gomes et al.").
  running-author: [],
  // Sem autores, resumo nem palavras-chave na 1.ª página: os nomes estão só na capa.
  lang: "pt",
  // LNCS: mancha de texto de 12,2 cm × 19,3 cm, aqui centrada numa folha A4.
  page-config: (paper: "a4", margin: (left: 44mm, right: 44mm, top: 50mm, bottom: 54mm)),
  bibliography: bibliography("referencias.bib", title: "Referências"),
)

// Figuras e tabelas flutuam para o topo ou o fundo da página, como no LaTeX (LNCS),
// em vez de deixarem espaços em branco quando não cabem no fim de uma página.
#set figure(placement: auto)
// Português europeu nas referências cruzadas (o Typst escreve "Seção").
#set text(region: "PT")
#set heading(supplement: [Secção])
// Texto das tabelas alinhado à esquerda (justificado abre buracos em colunas estreitas).
#show table: set par(justify: false)

#include "seccoes/1-introducao.typ"
#include "seccoes/2-arquitetura.typ"
#include "seccoes/3-decisoes.typ"
#include "seccoes/4-protocolos.typ"
#include "seccoes/5-sequencia.typ"
#include "seccoes/6-testes.typ"
#include "seccoes/7-conclusao.typ"
