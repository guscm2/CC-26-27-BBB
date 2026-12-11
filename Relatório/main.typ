// Relatório do TP2 — Comunicações por Computador 2026/27 (formato LNCS, enunciado §8.2).
// Compilar a partir da raiz do projeto:
//   typst compile Relatório/main.typ Relatório/relatorio.pdf   (uma vez)
//   typst watch   Relatório/main.typ Relatório/relatorio.pdf   (recompila a cada gravação)
// Na entrega, o relatorio.pdf vai para a raiz do arquivo .zip (enunciado §8.1).

#import "@preview/fine-lncs:0.6.5": author, institute, lncs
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
// A página a seguir à capa é a página 1 do artigo.
#counter(page).update(1)

// O modelo escreve estas palavras em inglês; só na 1.ª página do artigo.
#show "Abstract.": "Resumo."
#show "Keywords:": "Palavras-chave:"
#show regex(",\s*and\b"): it => context {
  if counter(page).get().first() == 1 { " e" } else { it }
}

#let uminho = institute(
  "Universidade do Minho",
  addr: "Braga, Portugal",
  email: "{a111836,a111656,a112031}@alunos.uminho.pt",
)

#show: lncs.with(
  title: [Sistema de Vigilância e Alerta Ambiental: publicação/subscrição sobre TCP e UDP],
  running-title: [Sistema de Vigilância e Alerta Ambiental],
  // Sem nomes no cabeçalho das páginas pares (o modelo poria "C. Gomes et al.").
  running-author: [],
  authors: (
    author("Cristiano Gomes", insts: (uminho)),
    author("Gustavo Martins", insts: (uminho)),
    author("André Almeida", insts: (uminho)),
  ),
  abstract: [
    Resumo de 15 a 250 palavras: o problema (publicação/subscrição com duas garantias de
    entrega), a solução (dois protocolos binários, SubControl sobre TCP e EventCast sobre
    UDP, com fiabilidade ao nível aplicacional), a extensão a vários brokers e os
    principais resultados dos testes no CORE.
  ],
  keywords: ("publicação/subscrição", "fiabilidade sobre UDP", "at-least-once",
             "exactly-once", "flooding"),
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
