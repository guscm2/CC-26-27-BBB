#import "../utils.typ": por-fazer

= Diagramas de sequência <sec:sequencia>

#por-fazer[
  ~1,5 páginas. Enunciado §8.2: _diagramas de sequência de uma execução simulada — um dry
  run — com o valor dos campos em cada mensagem_. Usar os valores reais da captura da
  Fase 1 (`docs/core.md` §5): sessão do publisher e do subscriber, SUBSCRIBE/OK, uma
  publicação G1 e uma G2 até ao ACK do subscriber, BYE. Opcional: uma publicação a
  atravessar os três brokers (Fase 4), mostrando que o `transmission_id` e o `session_id`
  mudam em cada salto e o `message_id` não.
]
