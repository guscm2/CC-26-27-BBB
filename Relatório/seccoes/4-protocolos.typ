#import "../utils.typ": tabela

= Especificação dos protocolos <sec:protocolos>

O sistema usa dois protocolos aplicacionais, cada um com o seu cabeçalho fixo: o
*SubControl*, plano de controlo sobre TCP (sessão, subscrições e fecho), e o
*EventCast*, plano de dados sobre UDP (publicações, entregas e confirmações). Todos
os campos são construídos e lidos um a um com `struct.pack` e `struct.unpack`, da
biblioteca padrão do Python, como inteiros sem sinal em ordem de rede (_big
endian_); não se usa nenhuma biblioteca de serialização. Valem três regras gerais:
os identificadores (`transmission_id`, `session_id` e `message_id`) têm 4 bytes e as
portas 2 bytes; um texto (identificador, filtro ou motivo de erro) é um byte com o
seu comprimento seguido desses bytes em UTF-8, até 255 bytes; e tudo o que vai por
TCP usa o cabeçalho SubControl e tudo o que vai por UDP o cabeçalho EventCast. As
razões de cada escolha estão na @sec:decisoes.

== Cabeçalhos <sec:cabecalhos>

A @fig:cabecalhos mostra os dois cabeçalhos fixos. Ambos começam pelo mesmo byte,
com o tipo de mensagem (4 bits), a garantia de entrega, ou _qos_ (2 bits: 1 para G1,
2 para G2 e 0 nos tipos sem garantia), e 2 bits reservados, sempre a zero.

- *SubControl (7 bytes):* o *comprimento* (2 bytes) é o número de bytes do corpo e
  delimita as mensagens no fluxo TCP; o `transmission_id` (4 bytes) numera cada
  pedido e é repetido na resposta (WELCOME, OK ou ERROR), que fica assim associada
  ao pedido a que responde.
- *EventCast (9 bytes):* o `transmission_id` (4 bytes) é o número de sequência deste
  envio, que o ACK repete para dizer o que confirma; o `session_id` (4 bytes)
  identifica a sessão a que o datagrama pertence nesse salto.

A @tab:tipos lista os dez tipos. Os valores 0 e 11–15 estão livres, e um tipo que
chegue pelo transporte errado é rejeitado. Lido em hexadecimal, o primeiro algarismo
do 1.º byte é o tipo e o segundo é `4` para G1, `8` para G2 e `0` sem garantia.

#figure(
  kind: image,
  {
    set text(8pt)
    let posicao(corpo) = table.cell(stroke: none, text(7pt, corpo))
    let campos(colunas, ..celulas) = table(
      columns: colunas, stroke: 0.5pt, align: center + horizon, inset: (y: 3pt),
      ..celulas,
    )
    align(left)[*SubControl* (TCP, 7 bytes)]
    campos((12mm, 11mm, 11mm, 1fr, 2fr),
      table.cell(colspan: 3, stroke: none, text(7pt)[byte 0]),
      posicao[bytes 1–2], posicao[bytes 3–6],
      [tipo], [qos], [res.], [comprimento], [`transmission_id`],
      [4 bits], [2 bits], [2 bits], [16 bits], [32 bits],
    )
    v(3mm)
    align(left)[*EventCast* (UDP, 9 bytes)]
    campos((12mm, 11mm, 11mm, 1fr, 1fr),
      table.cell(colspan: 3, stroke: none, text(7pt)[byte 0]),
      posicao[bytes 1–4], posicao[bytes 5–8],
      [tipo], [qos], [res.], [`transmission_id`], [`session_id`],
      [4 bits], [2 bits], [2 bits], [32 bits], [32 bits],
    )
  },
  caption: [Os dois cabeçalhos fixos. O 1.º byte é igual nos dois; o byte 0 está
    ampliado e os restantes campos estão à escala.],
) <fig:cabecalhos>

#figure(
  tabela((auto, auto, auto, auto, auto),
    ([Tipo], [Valor], [Protocolo], [qos], [1.º byte]),
    [HELLO], [1], [SubControl], [0], [`10`],
    [WELCOME], [2], [SubControl], [0], [`20`],
    [SUBSCRIBE], [3], [SubControl], [1 ou 2, da subscrição], [`34` / `38`],
    [UNSUBSCRIBE], [4], [SubControl], [0], [`40`],
    [OK], [5], [SubControl], [0], [`50`],
    [ERROR], [6], [SubControl], [0], [`60`],
    [BYE], [7], [SubControl], [0], [`70`],
    [PUBLISH], [8], [EventCast], [1 ou 2, do fluxo], [`84` / `88`],
    [DELIVER], [9], [EventCast], [1 ou 2, efetiva], [`94` / `98`],
    [ACK], [10], [EventCast], [0], [`a0`],
  ),
  caption: [Tipos de mensagem e valor do 1.º byte em hexadecimal.],
) <tab:tipos>

== Mensagens do SubControl <sec:subcontrol>

Cada mensagem SubControl é o cabeçalho de 7 bytes seguido de um corpo próprio do
tipo, descrito na @tab:subcontrol. Os pedidos do cliente (HELLO, SUBSCRIBE,
UNSUBSCRIBE e BYE) são numerados por um contador que começa em 1; o broker responde
a cada um com o mesmo `transmission_id`. O maior corpo possível é o de um WELCOME
com um identificador de 255 bytes (262 bytes).

#figure(
  tabela((auto, auto, 1fr),
    ([Mensagem], [Sentido], [Corpo (bytes) e significado]),
    [HELLO], [cliente → broker],
      [papel (1) · porta UDP (2) · identificador (texto). Abre a sessão: papel 1 =
       publisher, 2 = subscriber, 3 = broker vizinho; porta onde vai receber UDP.],
    [WELCOME], [broker → cliente],
      [`session_id` (4) · porta UDP (2) · identificador do broker (texto). Aceita a
       sessão e dá ao cliente o `session_id` e a porta de dados do broker.],
    [SUBSCRIBE], [subscriber → broker],
      [filtro (texto). Acrescenta um filtro; a garantia pedida vai no 1.º byte.],
    [UNSUBSCRIBE], [subscriber → broker], [filtro (texto). Retira o filtro.],
    [OK], [broker → cliente], [vazio. O pedido foi aceite.],
    [ERROR], [broker → cliente], [motivo (texto). O pedido foi recusado.],
    [BYE], [cliente → broker], [vazio. Fecho ordenado da sessão.],
  ),
  caption: [Corpo das mensagens SubControl, a seguir ao cabeçalho de 7 bytes.],
) <tab:subcontrol>

== Mensagens do EventCast <sec:eventcast>

O PUBLISH (do publisher para o broker, ou entre brokers vizinhos) e o DELIVER (do
broker para um subscriber) têm o mesmo formato: depois do cabeçalho fixo vem um
cabeçalho variável com os campos da @tab:publicacao e, por fim, o payload. O ACK é
só o cabeçalho fixo, com 9 bytes. O payload é o único conteúdo opaco: o publisher
gera um texto sintético, `reading N of C` (leitura N de um fluxo de C), e o broker
copia-o do PUBLISH para o DELIVER sem o ler. Um PUBLISH ou DELIVER tem de ter
exatamente $9 + 7 + t + p$ bytes, em que $t$ e $p$ são os tamanhos do tópico e do
payload, e um ACK exatamente 9 bytes. A @sec:sequencia mostra o valor de todos os
campos em mensagens concretas.

#figure(
  tabela((auto, auto, 1fr),
    ([Campo], [Bytes], [Significado]),
    [`message_id`], [4], [identifica a publicação de ponta a ponta, com o tópico],
    [tamanho do tópico], [1], [número de bytes do tópico (até 255)],
    [tamanho do payload], [2], [número de bytes do payload],
    [tópico], [variável], [`regiao/estacao/metrica`, em UTF-8],
    [payload], [variável], [conteúdo opaco, em UTF-8],
  ),
  caption: [Cabeçalho variável e payload do PUBLISH e do DELIVER.],
) <tab:publicacao>

Ao reencaminhar, o broker reescreve só o cabeçalho fixo: o tipo passa a DELIVER
(ou fica PUBLISH, para um vizinho), o `transmission_id` e o `session_id` passam a
ser os do salto seguinte, e o qos passa a ser a garantia efetiva dessa entrega. O `message_id`, os dois tamanhos, o tópico e o payload chegam
ao subscriber inalterados. São, como pede o enunciado, dois identificadores com
dois âmbitos (@tab:ids).

#figure(
  tabela((auto, 1fr, auto),
    ([Identificador], [Quem o escolhe], [Âmbito]),
    [`transmission_id`], [cada emissor, com um contador próprio a partir de 1 (o
      broker tem um contador por destino)], [um salto],
    [`session_id`], [o broker, ao acaso, no WELCOME], [uma sessão],
    [`message_id`], [o publisher, com um contador a partir de 1], [ponta a ponta],
  ),
  caption: [Os três identificadores e o seu âmbito.],
) <tab:ids>

== Mecanismos <sec:mecanismos>

*Delimitação de mensagens.* O recetor TCP acumula o que chega e só retira uma
mensagem quando já tem os 7 bytes do cabeçalho e os bytes do corpo indicados pelo
comprimento; uma mensagem partida em vários segmentos espera pelo resto, e várias
mensagens no mesmo segmento são separadas pelo mesmo campo. No UDP, cada datagrama é
exatamente uma mensagem.

*Sessão.* O cliente liga-se por TCP ao endereço de controlo do broker, abre um socket
UDP numa porta efémera e anuncia-a no HELLO. O broker escolhe um `session_id`
aleatório de 32 bits, não nulo e sem uso, e responde com o WELCOME, que traz também a
sua porta de dados. O broker só aceita datagramas da sessão depois de o WELCOME estar
todo escrito no socket TCP, e o cliente só envia UDP depois de o receber. A partir
daí, um datagrama só é aceite se o seu `session_id` corresponder a uma sessão ativa,
com o papel certo, e vier do IP da ligação TCP e da porta anunciada no HELLO.

*Confirmação e retransmissão.* O emissor (o publisher, para o broker; o broker, para
cada subscriber ou vizinho) não espera pelo ACK de uma mensagem para enviar a
seguinte: guarda cada transmissão por confirmar, indexada pelo `transmission_id`, e
reenvia os mesmos bytes ao fim de 250 ms sem ACK. Cada ACK confirma uma só
transmissão; não há janela máxima. O broker confirma um PUBLISH assim que o aceita, e
mantém, para cada destino, o seu contador, os seus pendentes e a sua retransmissão.

*Garantias e eliminação de duplicados.* A garantia de cada entrega é a mais fraca
entre a do fluxo e a mais forte dos filtros do subscriber que correspondem ao tópico,
e vai no 1.º byte do DELIVER. Com filtros sobrepostos, o broker envia uma única
cópia. Em G2, o subscriber guarda os pares (tópico, `message_id`) já registados: uma
repetição não é registada, mas é confirmada. Em G1 não há tabela. O subscriber
escreve a linha no registo, e força a sua escrita no ficheiro, antes de enviar o ACK.
O broker guarda também, por emissor, os pares G2 já recebidos, e não gera entregas
novas para um PUBLISH G2 repetido.

*Validação e mensagens truncadas.* Uma mensagem é rejeitada se o tipo não existir
ou pertencer ao outro protocolo, se os bits reservados não forem zero, se o qos for
impossível para o tipo (1 ou 2 no SUBSCRIBE, PUBLISH e DELIVER; 0 nos restantes), se
um campo acabar antes do fim, se sobrarem bytes, se um texto não for UTF-8 válido
ou se um tópico ou filtro não cumprir as regras do enunciado. Um datagrama com
menos de 9 bytes (cabeçalho truncado) ou com um tamanho diferente do anunciado é
descartado sem afetar as outras sessões; como não é confirmado, o emissor acaba por
o retransmitir. No TCP, um cabeçalho incompleto é normal e o recetor espera pelos
bytes que faltam; um cabeçalho inválido fecha a ligação, e um corpo inválido num
pedido completo recebe ERROR. Os contadores de 32 bits nunca dão a volta: se um se
esgotasse, a sessão terminaria.

*Expulsão e cancelamento.* Para cada subscriber (ou vizinho) com transmissões
pendentes, o broker conta o tempo desde o primeiro pendente e recomeça a contagem a
cada ACK; sem pendentes, não conta. Ao atingir `evict_after`, fecha a ligação TCP e
descarta a sessão, os filtros e os pendentes, e o subscriber termina sem registar
mais nada. Um UNSUBSCRIBE retira o filtro e os pendentes de tópicos que deixaram de
interessar ao subscriber.

*Entre brokers.* Os vizinhos usam os mesmos dois protocolos e as mesmas mensagens.
Cada broker liga-se só aos vizinhos da configuração (`peer`), e, de cada par, abre a
sessão o de menor (IP, porta de controlo): HELLO com o papel 3, a sua porta de dados
e o seu identificador, a que o outro responde com WELCOME. Um HELLO com o papel 3 só
é aceite vindo do IP de um vizinho configurado, e a sessão serve os dois sentidos.
Cada publicação aceite é entregue aos subscribers locais interessados e enviada como
PUBLISH, com a garantia do fluxo, a todos os vizinhos exceto àquele de onde veio
(_flooding_ com _split horizon_), e é confirmada salto a salto. As subscrições não
saem do broker onde foram feitas, e um broker recusa (ERROR) um SUBSCRIBE vindo de um
vizinho. Um vizinho que deixa de confirmar é expulso como um subscriber, e quem tinha
aberto a sessão volta a tentar a cada 100 ms.

== Temporizadores <sec:temporizadores>

A @tab:temporizadores resume os temporizadores. Todos são verificados em cada
iteração do ciclo de eventos de cada processo, que espera no máximo 20 ms nos
clientes e 50 ms no broker; é essa a sua resolução.

#figure(
  text(size: 8pt, tabela((auto, auto, 1fr),
    ([Temporizador], [Valor], [Onde corre e o que acontece quando expira]),
    [Retransmissão], [250 ms], [publisher e broker (por destino): reenvia a
      transmissão sem ACK, com os mesmos bytes],
    [`evict_after`], [config.], [broker, por subscriber ou vizinho com pendentes:
      fecha a sessão e descarta os pendentes],
    [Nova ligação], [100 ms], [clientes e broker que abre a sessão com um vizinho:
      volta a tentar a ligação TCP],
    [Sessão], [10 s], [clientes, desde o arranque: terminam com erro se o WELCOME
      não chegar],
    [Resposta], [10 s], [clientes: terminam com erro se um pedido ficar sem resposta],
    [`start_after`], [config.], [publisher, desde o WELCOME: começa a publicar],
    [`drain`], [config.], [publisher, desde a última publicação: termina (antes, se
      tudo estiver confirmado)],
    [`duration`], [config.], [broker e subscriber, desde o arranque: terminam (o
      subscriber envia BYE)],
    [`at`], [config.], [subscriber, desde o arranque: envia SUBSCRIBE ou
      UNSUBSCRIBE],
  )),
  caption: [Temporizadores, valores e efeito quando expiram.],
) <tab:temporizadores>

// Barreira: as figuras desta secção não passam para a seguinte.
#place.flush()
