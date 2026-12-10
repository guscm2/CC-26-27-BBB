#import "../utils.typ": por-fazer

= Decisões de desenho <sec:decisoes>

#por-fazer[
  ~2 páginas. Enunciado §8.2: _as decisões de desenho, cada uma com a sua justificação_.
  Uma subsecção ou um parágrafo por decisão, sempre "o quê" + "porquê" (+ alternativa
  rejeitada). Fonte: `docs/protocol.md`. Decisões a cobrir:
  + Dois cabeçalhos fixos, um por protocolo (só o TCP precisa de comprimento; só o UDP
    precisa de `session_id`).
  + Identificadores de 4 bytes que nunca dão a volta: `transmission_id` por salto,
    `message_id` de ponta a ponta, `session_id` aleatório.
  + Tópico no cabeçalho variável; payload opaco com o seu comprimento.
  + Retransmissão seletiva com _pipelining_, RTO fixo de 250 ms, ACK não cumulativo.
  + G2: eliminação de duplicados no subscritor por (tópico, `message_id`); G1 sem tabela.
  + Garantia efetiva `min(fluxo, maior filtro)`, indicada no cabeçalho do DELIVER.
  + Cópia única com filtros sobrepostos, decidida no broker (poupa a rede).
  + Expulsão: prazo contado só enquanto há algo por entregar.
  + Fase 4: flooding com _split horizon_; quem abre a sessão entre vizinhos; o que fazer
    a um vizinho que deixa de confirmar; quando a propagação de subscrições compensaria.
]
