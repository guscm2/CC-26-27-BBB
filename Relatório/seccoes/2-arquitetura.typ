#import "../utils.typ": tabela
#import "@preview/fletcher:0.5.8" as fletcher: diagram, node, edge

= Arquitetura <sec:arquitetura>

O sistema tem três tipos de processo: o _publisher_ (um sensor, que gera as
leituras que a configuração pede), o _broker_ (que faz a correspondência entre
publicações e subscrições) e o _subscriber_ (um centro de operações, que regista
cada publicação que lhe é entregue). Cada processo é lançado pelo `run.sh`, que
chama `src/main.py` com o papel, o identificador (`--id`) e o ficheiro de
configuração (`--config`). Não há interface: cada processo lê a configuração, faz o
que ela diz e termina sozinho quando se esgota a `duration` (broker e subscriber)
ou o `drain` (publisher). O código usa apenas a biblioteca padrão do Python 3 e está
dividido em `protocol.py` (formatos e validação das mensagens, partilhado por
todos), `config.py` (leitura das configurações), `client.py` (a parte comum ao
publisher e ao subscriber: sessão TCP, socket UDP e ciclo de eventos) e um módulo
por papel.

== Como os processos se ligam <sec:ligacoes>

Cada cliente (publisher ou subscriber) conhece apenas o endereço de controlo do
broker. Abre uma ligação TCP para esse endereço, por onde corre o SubControl, e um
socket UDP numa porta efémera, por onde corre o EventCast; a porta de dados do
broker chega-lhe no WELCOME (@sec:protocolos). O broker tem um único socket TCP à
escuta, que aceita uma ligação por cliente, e um único socket UDP, partilhado por
todas as sessões e distinguido pelo `session_id` de cada datagrama. Publisher e
subscriber nunca comunicam diretamente: tudo passa pelo broker (@fig:arquitetura).

#figure(
  kind: image,
  {
    set text(8pt)
    diagram(
      spacing: (30mm, 6mm),
      node-stroke: 0.6pt,
      node-inset: 5pt,
      node((0, 0), [*publisher*\ _sensor_], name: <p>),
      node((1, 0), [*broker*], name: <b>),
      node((2, 0), [*subscriber*\ _centro de operações_], name: <s>),
      edge(<p>, <b>, "<->", stroke: (dash: "dashed"), bend: 30deg,
        text(7pt)[HELLO, BYE ⇄\ WELCOME, OK]),
      edge(<p>, <b>, "<->", bend: -30deg, label-side: right,
        text(7pt)[PUBLISH ⇄ ACK]),
      edge(<b>, <s>, "<->", stroke: (dash: "dashed"), bend: 30deg,
        text(7pt)[HELLO, (UN)SUBSCRIBE, BYE ⇄\ WELCOME, OK, ERROR]),
      edge(<b>, <s>, "<->", bend: -30deg, label-side: right,
        text(7pt)[DELIVER ⇄ ACK]),
    )
  },
  caption: [As três entidades e os dois protocolos: a tracejado o SubControl, sobre
    TCP; a cheio o EventCast, sobre UDP.],
) <fig:arquitetura>

== Concorrência

Cada processo tem um só fio de execução, organizado como um ciclo de eventos sobre
sockets não bloqueantes (módulo `selectors`). Em cada iteração, o processo trata os
temporizadores que expiraram (retransmissões, expulsões, publicações agendadas e
ações `at`) e depois espera por atividade nos sockets durante, no máximo, 20 ms
(clientes) ou 50 ms (broker). Nenhuma operação fica bloqueada à espera de um ACK: o
que falta confirmar fica registado como pendente e é tratado nas iterações
seguintes. Para que um cliente muito ativo não atrase os outros, cada evento de
leitura no socket UDP trata no máximo 64 datagramas, e o que fica por enviar numa ligação TCP é
guardado num buffer de saída, limitado a 1 MiB por ligação. Não havendo vários fios
de execução, não há estado partilhado nem trincos.

== Estado de cada processo

A @tab:estado resume o que cada processo guarda em memória. O broker é o único com
estado por destino: cada subscriber (e, na Fase 4, cada vizinho) tem o seu contador
de `transmission_id`, os seus pendentes e o seu prazo de expulsão, o que torna as
entregas independentes entre si.

#figure(
  {
    let grupo(nome) = table.cell(colspan: 2, inset: (top: 4pt, bottom: 2pt),
      text(weight: "bold", nome))
    tabela((38%, 1fr),
      ([Estado], [Para que serve]),
      grupo[Broker],
      [sessões, por `session_id`: ligação TCP, papel, identificador e endereço UDP],
        [validar a origem de cada datagrama e saber para onde enviar],
      [filtros de cada subscriber (filtro → qos)],
        [decidir a quem entregar e com que garantia],
      [pendentes por destino (`transmission_id` → datagrama, tópico, último envio) e
       contador de `transmission_id`],
        [retransmissão seletiva; o tópico permite cancelar pendentes após um
         UNSUBSCRIBE],
      [início da espera por ACK, por destino], [expulsão ao fim de `evict_after`],
      [pares G2 recebidos de cada emissor (tópico, `message_id`)],
        [não gerar entregas repetidas quando se perde um ACK],
      [vizinhos a ligar e próxima tentativa (Fase 4)],
        [abrir e reabrir as sessões com os vizinhos],
      grupo[Publisher],
      [agenda dos fluxos (próxima hora, fluxo, leituras já geradas)],
        [publicar vários fluxos em paralelo, cada um ao seu ritmo (`rate`)],
      [contadores de `message_id` e de `transmission_id`], [numerar publicações e envios],
      [pendentes (`transmission_id` → datagrama, último envio) e prazo do `drain`],
        [retransmitir até ao ACK ou ao fim do `drain`],
      grupo[Subscriber],
      [filtros atuais (filtro → qos)],
        [não registar entregas de um filtro já cancelado (mas confirmá-las)],
      [pares G2 registados (tópico, `message_id`)], [eliminação de duplicados em G2],
      [ações `at` ordenadas e índice da próxima], [subscrever e cancelar na hora certa],
      grupo[Publisher e subscriber],
      [`session_id`, endereço de dados do broker e pedidos de controlo sem resposta],
        [enviar UDP para o sítio certo; detetar um broker que não responde],
    )
  },
  caption: [Estado que cada processo mantém em memória.],
) <tab:estado>

== Vários brokers

Na Fase 4 correm três brokers, ligados em linha pelas chaves `peer` da
configuração (@fig:brokers). Cada cliente continua ligado a um só broker, o da sua
configuração. Entre dois vizinhos há uma única sessão, aberta pelo de menor endereço,
que se comporta como um cliente: envia HELLO com o papel 3 e recebe WELCOME. Para o
broker, um vizinho é uma sessão que tanto envia como recebe publicações: recebe-as
todas, exceto as que vieram dele (_flooding_ com _split horizon_), com os mesmos
pendentes, retransmissões e expulsão de um subscriber. Assim, uma publicação feita
no broker1 chega a um subscriber do broker3 depois de dois saltos entre brokers.

#figure(
  kind: image,
  {
    set text(8pt)
    diagram(
      spacing: (24mm, 9mm),
      node-stroke: 0.6pt,
      node-inset: 5pt,
      node((0, 0), [*broker1*], name: <b1>),
      node((1, 0), [*broker2*], name: <b2>),
      node((2, 0), [*broker3*], name: <b3>),
      edge(<b1>, <b2>, "-|>", stroke: (dash: "dashed"), bend: 25deg,
        text(7pt)[abre a sessão]),
      edge(<b2>, <b3>, "-|>", stroke: (dash: "dashed"), bend: 25deg,
        text(7pt)[abre a sessão]),
      edge(<b1>, <b2>, "<->", bend: -25deg, label-side: right, text(7pt)[PUBLISH ⇄ ACK]),
      edge(<b2>, <b3>, "<->", bend: -25deg, label-side: right, text(7pt)[PUBLISH ⇄ ACK]),
      node((0, 1.3), [pub1, pub2, sub4], stroke: none, name: <c1>),
      node((1, 1.3), [sub3], stroke: none, name: <c2>),
      node((2, 1.3), [pub3, sub1, sub2], stroke: none, name: <c3>),
      edge(<c1>, <b1>, "-"),
      edge(<c2>, <b2>, "-"),
      edge(<c3>, <b3>, "-"),
    )
  },
  caption: [Os três brokers da Fase 4 e os clientes de cada um, nos ensaios da
    @sec:testes-fase4. A tracejado, o sentido em que se abre cada sessão SubControl.],
) <fig:brokers>
