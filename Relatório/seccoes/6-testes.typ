#import "../utils.typ": por-fazer

= Testes e resultados <sec:testes>

#por-fazer[
  ~4 páginas. Enunciado §8.2: _para cada teste, as condições da rede, a carga e o que se
  observou nos registos e na captura_. Procedimentos e valores esperados em
  `docs/core.md`; pôr as saídas de `verifica`/`custo` e as imagens das capturas em
  `Relatório/dados/` e `Relatório/figuras/`.
]

== Ambiente de testes <sec:ambiente>

#por-fazer[Topologia do CORE (figura), versões, como se introduziram perdas e SIGSTOP.]

== Fiabilidade com perdas e expulsão (Fase 2) <sec:testes-fase2>

#por-fazer[
  Ensaios 2.1–2.5: base, 10 % de perda na L1, SIGSTOP de 2 s e de 8 s, subscriber sem dados.
  Na captura: retransmissão só do que se perdeu, várias em trânsito, FIN na expulsão.
]

== Vários subscritores e G2 (Fase 3) <sec:testes-fase3>

#por-fazer[
  Ensaios 3.1–3.4: tabela por subscriber (pedidas, em falta, linhas repetidas, garantia
  efetiva); filtros sobrepostos (uma cópia), seletividade e cancelamento (sub5),
  independência durante o SIGSTOP do sub6.
]

== Vários brokers (Fase 4) <sec:testes-fase4>

#por-fazer[
  Ensaios 4.1–4.5 e o custo por ligação: tabela PUBLISH/ACK/TCP por sentido, comparada com
  o mínimo necessário (o fluxo `south/station3/temperature` mostra o custo do flooding).
]
