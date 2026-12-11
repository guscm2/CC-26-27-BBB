= Diagramas de sequência <sec:sequencia>

// Diagrama de sequência desenhado à mão: uma linha de vida por entidade e uma
// mensagem por linha. Cada mensagem é um dicionário:
//   (p: "TCP" | "UDP", de: i, para: j, rotulo: [...], perdida: bool, nota: [...], t: [...])
// ou um separador: (sep: [...]).
#let sequencia(atores, xs, mensagens, passo: 8mm, cabeca: 7mm, largura: 122mm, fonte: 6.3pt) = {
  let n = mensagens.len()
  let altura = cabeca + n * passo + 2mm
  let seta(x0, x1, y, perdida, tcp) = {
    let fim = if perdida { x0 + (x1 - x0) * 0.62 } else { x1 }
    let dir = if x1 > x0 { 1 } else { -1 }
    let traco = if tcp { (thickness: 0.6pt, dash: (2pt, 1.3pt)) } else { 0.6pt }
    place(line(start: (x0, y), end: (fim, y), stroke: traco))
    if perdida {
      place(dx: fim - 1.5mm, dy: y - 1.5mm, box(width: 3mm, height: 3mm,
        align(center + horizon, text(9pt, weight: "bold", fill: rgb("#b00020"), sym.times))))
    } else {
      place(polygon(fill: black, stroke: none,
        (fim, y), (fim - dir * 1.8mm, y - 0.8mm), (fim - dir * 1.8mm, y + 0.8mm)))
    }
  }
  set par(justify: false)
  box(width: largura, height: altura, {
    // Cabeçalhos e linhas de vida.
    for (i, nome) in atores.enumerate() {
      let x = xs.at(i)
      place(dx: x - 9mm, dy: 0mm, box(width: 18mm, height: 5mm, stroke: 0.5pt,
        align(center + horizon, text(7pt, weight: "bold", nome))))
      place(line(start: (x, 5mm), end: (x, altura), stroke: (paint: gray, thickness: 0.4pt, dash: "dashed")))
    }
    // Faixas brancas por trás dos separadores, para não serem riscadas.
    for (k, m) in mensagens.enumerate() {
      if "sep" in m {
        let y = cabeca + (k + 0.82) * passo
        place(dx: 0mm, dy: y - 3.2mm, rect(width: largura, height: 4mm, fill: white, stroke: none))
      }
    }
    for (k, m) in mensagens.enumerate() {
      let y = cabeca + (k + 0.82) * passo
      if "sep" in m {
        place(dx: 0mm, dy: y - 2.5mm, box(width: largura, height: 3mm,
          align(center + horizon, text(6.5pt, style: "italic", fill: rgb("#444"), m.sep))))
        continue
      }
      let x0 = xs.at(m.de)
      let x1 = xs.at(m.para)
      let esq = calc.min(x0, x1)
      let w = calc.abs(x1 - x0)
      // Numa mensagem perdida, o rótulo encosta ao lado de onde ela parte, longe do ✕.
      let lado = if not m.at("perdida", default: false) { center }
        else if x1 > x0 { left } else { right }
      place(dx: esq + 1mm, dy: y - passo + 0.6mm, box(width: w - 2mm, height: passo - 2mm,
        align(lado + bottom, text(fonte, {
          if "p" in m { text(fonte * 0.87, weight: "bold", fill: rgb("#555"), m.p) + h(0.25em) }
          m.rotulo
        }))))
      seta(x0, x1, y, m.at("perdida", default: false), m.at("p", default: "") == "TCP")
      if "t" in m {
        place(dx: 0mm, dy: y - 2.6mm, box(width: 9mm, align(right, text(6pt, fill: rgb("#444"), m.t))))
      }
      if "nota" in m {
        place(dx: xs.last() + 1.5mm, dy: y - 2.8mm, box(width: largura - xs.last() - 1.5mm,
          text(6pt, style: "italic", fill: rgb("#1a5e20"), m.nota)))
      }
    }
  })
}

Esta secção acompanha duas execuções simuladas (_dry run_), com o valor de cada
campo em cada mensagem: uma com um só broker, com perdas, e outra com os três brokers
da Fase 4. Os bytes foram gerados com as funções do `protocol.py`, e os `session_id`
e as portas efémeras são os das capturas da Fase 1 e da Fase 4. Os inteiros estão em
decimal, exceto o 1.º byte e o `session_id`, em hexadecimal, como na captura.

== Um broker: sessão, subscrição e perdas

*Cenário.* O broker1 escuta em 10.0.3.20 (controlo 7310, dados 7311, `evict_after`
de 5 s). O sub1 subscreve `north/station7/*` em G2, com `duration` de 25 s; o pub1 publica duas humidades
em G2 (`publish = north/station7/humidity qos=2 count=2 rate=10`), com
`start_after` de 2 s. O tempo (_t_, em ms) conta a partir do HELLO do sub1. A
@fig:seq-controlo mostra o SubControl, a @fig:seq-dados o EventCast.

Cada pedido do cliente leva o número seguinte do seu contador, e a resposta repete-o.
O SUBSCRIBE leva a garantia no 1.º byte (`38` = tipo 3, qos 2) e o filtro no corpo
(1 byte de comprimento e 16 de texto). O pub1 só publica 2 s depois do WELCOME
(`start_after`), e envia o BYE logo que tudo fica confirmado, sem esperar pelo
`drain`; o sub1 envia-o ao fim da `duration`.

#figure(
  kind: image,
  sequencia(
    ([pub1], [broker1], [sub1]), (14mm, 58mm, 104mm), passo: 6.8mm,
    (
      (p: "TCP", de: 2, para: 1, t: [0], rotulo: [HELLO `10` · comp. 8 · tx 1\ papel 2 · porta 55861 · "sub1"]),
      (p: "TCP", de: 1, para: 2, t: [0], rotulo: [WELCOME `20` · comp. 14 · tx 1\ sessão `6f2422d8` · 7311 · "broker1"]),
      (p: "TCP", de: 2, para: 1, t: [1], rotulo: [SUBSCRIBE `38` · comp. 17 · tx 2\ "north/station7/\*"]),
      (p: "TCP", de: 1, para: 2, t: [1], rotulo: [OK `50` · comp. 0 · tx 2]),
      (p: "TCP", de: 0, para: 1, t: [1000], rotulo: [HELLO `10` · comp. 8 · tx 1\ papel 1 · porta 54716 · "pub1"]),
      (p: "TCP", de: 1, para: 0, t: [1000], rotulo: [WELCOME `20` · comp. 14 · tx 1\ sessão `f489b2f1` · 7311 · "broker1"]),
      (sep: [publicações (@fig:seq-dados)]),
      (p: "TCP", de: 0, para: 1, t: [3100], rotulo: [BYE `70` · comp. 0 · tx 2], nota: [tudo confirmado]),
      (p: "TCP", de: 1, para: 0, t: [3100], rotulo: [OK `50` · comp. 0 · tx 2]),
      (p: "TCP", de: 2, para: 1, t: [25000], rotulo: [BYE `70` · comp. 0 · tx 3], nota: [fim da `duration`]),
      (p: "TCP", de: 1, para: 2, t: [25000], rotulo: [OK `50` · comp. 0 · tx 3]),
    ),
  ),
  caption: [Dry run com um broker, plano de controlo (SubControl, sobre TCP, a
    tracejado): sessões, subscrição e fecho. Cada mensagem tem o 1.º byte (tipo e qos), o
    comprimento do corpo e o `transmission_id` (tx), e depois o corpo.],
) <fig:seq-controlo>

#figure(
  kind: image,
  sequencia(
    ([pub1], [broker1], [sub1]), (14mm, 58mm, 104mm), passo: 7.2mm,
    (
      (p: "UDP", de: 0, para: 1, t: [3000], rotulo: [PUBLISH `88` · tx 1 · msg 1\ `f489b2f1` · "reading 1 of 2"]),
      (p: "UDP", de: 1, para: 2, t: [3000], perdida: true, rotulo: [DELIVER `98` · tx 1 · msg 1\ `6f2422d8`], nota: [perde-se]),
      (p: "UDP", de: 1, para: 0, t: [3000], rotulo: [ACK `a0` · tx 1 · `f489b2f1`]),
      (p: "UDP", de: 0, para: 1, t: [3100], rotulo: [PUBLISH `88` · tx 2 · msg 2\ `f489b2f1` · "reading 2 of 2"]),
      (p: "UDP", de: 1, para: 2, t: [3100], rotulo: [DELIVER `98` · tx 2 · msg 2\ `6f2422d8`], nota: [regista msg 2]),
      (p: "UDP", de: 1, para: 0, t: [3100], rotulo: [ACK `a0` · tx 2 · `f489b2f1`]),
      (p: "UDP", de: 2, para: 1, t: [3100], perdida: true, rotulo: [ACK `a0` · tx 2 · `6f2422d8`], nota: [perde-se]),
      (sep: [250 ms sem ACK do tx 1: o broker repete só o tx 1]),
      (p: "UDP", de: 1, para: 2, t: [3250], rotulo: [DELIVER `98` · tx 1 · msg 1\ `6f2422d8`], nota: [regista msg 1]),
      (p: "UDP", de: 2, para: 1, t: [3250], rotulo: [ACK `a0` · tx 1 · `6f2422d8`]),
      (sep: [250 ms sem ACK do tx 2: o broker repete o tx 2]),
      (p: "UDP", de: 1, para: 2, t: [3350], rotulo: [DELIVER `98` · tx 2 · msg 2\ `6f2422d8`], nota: [G2 repetido:\ não regista]),
      (p: "UDP", de: 2, para: 1, t: [3350], rotulo: [ACK `a0` · tx 2 · `6f2422d8`]),
    ),
  ),
  caption: [Dry run com um broker, plano de dados (EventCast, sobre UDP, a cheio), com uma
    perda de DELIVER e uma perda de ACK (#text(fill: rgb("#b00020"), sym.times)). Cada datagrama tem o 1.º byte, o
    `transmission_id` (tx) e o `session_id`; o PUBLISH e o DELIVER têm ainda o
    `message_id` (msg), o tamanho do tópico (23) e do payload (14), o tópico
    `north/station7/humidity` e o payload, iguais no PUBLISH e no DELIVER. Cada
    PUBLISH e DELIVER tem 53 bytes e cada ACK 9. À direita, o que o sub1 regista.],
) <fig:seq-dados>

O primeiro DELIVER perde-se, mas o broker envia o segundo sem esperar por ele, e
fica com dois por confirmar. Ao fim de 250 ms sem ACK repete só o tx 1, com os mesmos
bytes, e o sub1 regista a publicação 2 antes da 1, porque a ordem não é garantida.
O ACK do tx 2 também se perde, pelo que o broker repete o tx 2; como já registou o
par (`north/station7/humidity`, 2) e a entrega é G2, o sub1 confirma-o sem o
registar outra vez (em G1, com o 1.º byte `94`, registá-lo-ia duas vezes). No fim,
o registo do sub1 tem as duas publicações, uma vez cada.

#place.flush()

== Três brokers: uma publicação através de dois saltos

#figure(
  kind: image,
  sequencia(
    ([pub2], [broker1], [broker2], [broker3], [sub1]), (9mm, 35mm, 61mm, 87mm, 113mm),
    passo: 8.4mm, fonte: 5.8pt,
    (
      (p: "TCP", de: 2, para: 3, rotulo: [HELLO `10` · tx 1\ papel 3 · "broker2"]),
      (p: "TCP", de: 3, para: 2, rotulo: [WELCOME `20`\ tx 1 · `a5ed4c00`]),
      (p: "TCP", de: 1, para: 2, rotulo: [HELLO `10` · tx 1\ papel 3 · "broker1"]),
      (p: "TCP", de: 2, para: 1, rotulo: [WELCOME `20`\ tx 1 · `58d249ae`]),
      (p: "TCP", de: 4, para: 3, rotulo: [SUBSCRIBE `38`\ tx 2 · "north/\*"]),
      (p: "TCP", de: 3, para: 4, rotulo: [OK `50` · tx 2]),
      (sep: [a subscrição fica no broker3: nada segue para o broker2]),
      (p: "UDP", de: 0, para: 1, rotulo: [PUBLISH `88`\ tx 100 · msg 100\ `dd155ceb`]),
      (p: "UDP", de: 1, para: 2, rotulo: [PUBLISH `88`\ tx 250 · msg 100\ `58d249ae`]),
      (p: "UDP", de: 1, para: 0, rotulo: [ACK `a0` · tx 100\ `dd155ceb`]),
      (p: "UDP", de: 2, para: 3, rotulo: [PUBLISH `88`\ tx 250 · msg 100\ `a5ed4c00`]),
      (p: "UDP", de: 3, para: 4, rotulo: [DELIVER `98`\ tx 200 · msg 100\ `c014b045`]),
      (p: "UDP", de: 4, para: 3, rotulo: [ACK `a0` · tx 200\ `c014b045`]),
      (p: "UDP", de: 3, para: 2, rotulo: [ACK `a0` · tx 250\ `a5ed4c00`]),
      (p: "UDP", de: 2, para: 1, rotulo: [ACK `a0` · tx 250\ `58d249ae`]),
    ),
  ),
  caption: [Dry run com três brokers, com os valores da captura do ensaio 4.1 (a
    tracejado o SubControl, sobre TCP; a cheio o EventCast, sobre UDP): as
    sessões entre vizinhos, a subscrição do sub1 e a humidade 100 do pub2 até ao
    sub1. Cada datagrama mostra o 1.º byte, o `transmission_id` (tx) e o
    `session_id` do salto, e o PUBLISH e o DELIVER o `message_id` (msg); o tópico
    e o payload são os mesmos em todos. Os HELLO levam também a porta de dados do
    broker (7311).],
) <fig:seq-brokers>

*Cenário.* O do ensaio 4.1 (@sec:testes-fase4), com os valores da sua captura: o
broker1 abre a sessão com o broker2, e o broker2 com o broker3. O sub1, no broker3,
subscreve `north/*` em G2, e o pub2, no broker1, publica a humidade em G2. A
@fig:seq-brokers segue a humidade 100 (`message_id` 100, payload "reading 100 of
500", 57 bytes) do pub2 até ao sub1, na ordem em que os pacotes aparecem nas
capturas.

A subscrição do sub1 fica no broker3: com _flooding_, os brokers não trocam
subscrições. Em cada salto, o emissor põe o seu próprio `transmission_id` (o pub2 o
100, o broker1 e o broker2 o 250 de cada ligação, o broker3 o 200 da entrega ao sub1)
e o `session_id` dessa ligação, enquanto o `message_id`, o tópico e o payload chegam
ao sub1 sem mudar. Cada ACK só diz respeito ao seu salto: o broker1 confirma a
publicação ao pub2 antes de o broker2 a confirmar a ele.

// Barreira: as figuras desta secção não passam para a seguinte.
#place.flush()
