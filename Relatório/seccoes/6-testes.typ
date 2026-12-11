#import "../utils.typ": tabela

= Testes e resultados <sec:testes>

Esta secção descreve os ensaios de cada fase. Para cada um, indica as condições
da rede e a carga, e o que se observou nos registos e na captura.

== Ambiente de testes <sec:ambiente>

Todos os ensaios correram no CORE, na topologia fixa do enunciado
(@fig:topologia): quatro routers em anel (r1–r4), ligados pelas redes
10.0.11.0/24 a 10.0.14.0/24, e cinco LAN, uma por papel. Os publishers (sw1) e os
subscribers (sw2) estão em r1; broker1, broker2 e broker3 estão sozinhos nas
LAN de r2, r3 e r4. O encaminhamento é o OSPF dos routers; antes de cada sessão
de ensaios confirmou-se com `ping` e `traceroute` que todas as LAN se alcançavam
(@fig:traceroute): a partir do pub1, o broker1 fica a dois routers (r1 e r2, pela
L1), o broker2 a três (r1, r2 e r3, pela L1 e pela L2) e o broker3 a dois (r1 e
r4, pela L4). Nas três primeiras fases só corre o broker1, e uma publicação
atravessa a L1 duas vezes, do publisher ao broker e de volta ao subscriber; na
quarta correm os três.

#figure(
  image("../figuras/core-topologia.png", width: 100%),
  caption: [A topologia dos ensaios no CORE, com os endereços de cada interface.],
) <fig:topologia>

#figure(
  image("../figuras/traceroute.png", width: 65%),
  caption: [`traceroute` do pub1 para os três brokers, na consola do pub1.],
) <fig:traceroute>

*Como se correram os ensaios.* Na Fase 1, cada processo foi lançado à mão na
consola do seu nó. A partir da Fase 2, um _script_ corrido no terminal da VM lança
cada processo dentro do seu nó do CORE (com `vcmd`), sempre a partir de `/tmp` e
com o caminho completo do `run.sh`; introduz as perdas e as paragens nos instantes
previstos e guarda, por ensaio, os registos, a captura e a hora de cada ação. As
perdas são introduzidas com `tc qdisc replace dev <if> root netem loss 10%` nas
interfaces dos dois routers de cada ponta da ligação, pelo que afetam os dois
sentidos. Um subscriber é parado e retomado com `pkill -STOP` e `pkill -CONT` ao
seu processo (o `run.sh` faz `exec`, pelo que o processo é o grupo inteiro), e a
hora de cada sinal é registada com `date +%s%3N`, no mesmo relógio dos registos.


== Primeira publicação de ponta a ponta (Fase 1) <sec:testes-fase1>

*Condições e carga.* Rede sem perdas; um broker (broker1), um publisher (pub1)
e um subscriber (sub1). O pub1 publica uma temperatura em G1
(`north/station7/temperature`) e uma humidade em G2 (`north/station7/humidity`);
o sub1 subscreve `north/station7/*` em G2. Cada processo foi lançado na consola
do seu nó pelo `run.sh`, com a configuração da fase indicada por caminho
absoluto (@fig:f1-arranque), e terminou sozinho ao fim de `duration` ou `drain`.
A captura foi feita no broker1 com `tcpdump`, só nas portas do sistema (TCP 7310
e UDP 7311), e registou 33 pacotes.

#figure(
  placement: none,
  stack(dir: ttb, spacing: 1.5mm,
    image("../figuras/f1-cmd-broker.png", width: 100%),
    image("../figuras/f1-cmd-sub.png", width: 100%),
    image("../figuras/f1-cmd-pub.png", width: 100%),
  ),
  caption: [Fase 1: arranque do broker1, do sub1 e do pub1, cada um na consola do seu nó.],
) <fig:f1-arranque>

*Registos.* Os dois registos (@fig:f1-resultado) têm o formato
`<timestamp_ms> <id> <tópico> <message_id>` e as mesmas duas publicações: o sub1
entregou a temperatura e a humidade com os mesmos tópicos e os mesmos
`message_id` (1 e 2) que o pub1 escreveu. A primeira coluna está no relógio do
sistema, em milissegundos Unix: 1796935684827 corresponde a 10/12/2026 às
20:48:04, e o `date +%s%3N` corrido no fim do ensaio dá 1796935927167, o
mesmo relógio cerca de 4 minutos depois.
Cada entrega ficou registada no mesmo milissegundo da publicação.

#figure(
  placement: none,
  image("../figuras/f1-logs.png", width: 70%),
  caption: [Fase 1: os registos do pub1 e do sub1, e a hora do sistema em
    milissegundos Unix.],
) <fig:f1-resultado>

*Captura.* A @fig:f1-captura mostra o tráfego de cada cliente, com uma coluna
com os bytes de cada mensagem, cujo primeiro byte dá o tipo (@sec:protocolos).
No sub1 (@fig:f1-captura a), depois da ligação TCP (pacotes 1–3), o cliente
envia o HELLO (`10`, papel 2, porta UDP `da35` = 55861) e o broker responde com
o WELCOME (`20`), que traz o `session_id` (`6f2422d8`) e a porta de dados do
broker (`1c8f` = 7311): é por aqui que o cliente a conhece. Seguem-se o
SUBSCRIBE G2 (`38`) de `north/station7/*` e o OK (`50`). Só depois, aos 4,1 s,
aparece o primeiro datagrama: o DELIVER G1 da temperatura (`94`) e o DELIVER G2
da humidade (`98`), ambos com o `session_id` do WELCOME e os `message_id` 1 e 2
dos registos, enviados um a seguir ao outro antes de chegar qualquer ACK; os
dois ACK (`a0`, 9 bytes) confirmam os `transmission_id` 1 e 2.

No pub1 (@fig:f1-captura b) a sessão segue o mesmo padrão (HELLO com papel 1 e
porta `d5bc` = 54716, WELCOME com outro `session_id`, `f489b2f1`). O primeiro
datagrama, o PUBLISH G1 (`84`), parte 3,02 s depois do WELCOME, que é o
`start_after` da configuração; o PUBLISH G2 (`88`) segue logo atrás, e o broker
confirma os dois. Como tudo ficou confirmado, o pub1 não espera o `drain` e
envia logo o BYE (`70`).

Em ambos, o fecho é igual: o cliente envia o BYE e fecha a ligação sem esperar
resposta; o OK do broker chega a um socket já fechado, e o sistema operativo do
cliente responde com RST (último pacote de cada lista).

#figure(
  placement: none,
  stack(dir: ttb, spacing: 1mm,
    image("../figuras/ws-f1-sub1.png", width: 100%),
    align(center, text(8pt)[(a) sub1]),
    v(1mm),
    image("../figuras/ws-f1-pub1.png", width: 100%),
    align(center, text(8pt)[(b) pub1]),
  ),
  caption: [Fase 1: o tráfego de cada cliente na captura do broker1. A coluna
    _Data_ mostra os bytes de cada mensagem; o 1.º byte é o tipo. Em ambos, a
    sessão TCP fica estabelecida antes do primeiro datagrama UDP.],
) <fig:f1-captura>



== Fiabilidade com perdas e expulsão (Fase 2) <sec:testes-fase2>

*Condições e carga.* Um broker (broker1), um publisher (pub1) e um subscriber
(sub1). Em todos os ensaios, o pub1 publica 500 temperaturas em G1, 40 por
segundo durante 12,5 s, e o sub1 subscreve-as em G1; o `evict_after` é 5 s. No
2.1 não há perdas; no 2.2 há 10 % de perda nas duas pontas da L1; no 2.3 e no
2.4 o sub1 é parado por SIGSTOP durante 2 s e 8 s, cerca de 3 s depois do início
da publicação. A captura foi feita no broker1, e todos os processos terminaram
sozinhos, com código 0.

*Registos* (@tab:f2-resultados). Sem perdas, o sub1 registou as 500 publicações,
uma vez cada. Com perdas, registou as 500 em 609 linhas: em G1 não se eliminam
duplicados, e cada ACK perdido faz chegar outra vez uma publicação já recebida.
Com a paragem de 2 s registou as 500 em 706 linhas, porque as retransmissões que
ficaram à espera no socket durante a paragem foram registadas quando retomou. Com a de
8 s, registou só 118, todas anteriores à paragem: a última linha é de 3 ms
depois do SIGSTOP, e nada do que foi publicado depois foi entregue.

*Captura* (@tab:f2-resultados). Sem perdas, cada DELIVER teve o seu ACK e nada
foi retransmitido. Com perdas, 111 DELIVER foram retransmitidos, entre
0,255 e 0,299 s depois do original: os 250 ms do temporizador mais a resolução de
50 ms do ciclo do broker (@sec:temporizadores). Nenhuma retransmissão foi de um
DELIVER já confirmado, e o broker chegou a ter 8 em trânsito ao mesmo tempo: só
se repete o que se perdeu, sem parar os seguintes (@fig:f2-retransmissao). Com a
paragem de 2 s, o sub1 esteve 2,03 s sem confirmar e o broker não fechou a
sessão. Com a de 8 s, o broker fechou-a 5,03 s depois do último ACK
(@fig:f2-expulsao) e não voltou a enviar-lhe nada; quando retomou, o sub1 viu a
sessão fechada e terminou.

#figure(
  placement: none,
  text(size: 8pt, tabela((auto, auto, auto, auto, auto, auto, auto, auto),
    ([Ensaio], [Publ.], [Linhas], [Difer.], [DELIVER], [Transm.], [ACK], [Fecho da sessão]),
    [2.1 sem perdas], [500], [500], [500], [500], [500], [500], [BYE do sub1],
    [2.2 perdas na L1], [500], [609], [500], [673], [538], [538], [BYE do sub1],
    [2.3 sub1 parado 2 s], [500], [706], [500], [778], [500], [706], [BYE do sub1],
    [2.4 sub1 parado 8 s], [500], [118], [118], [2082], [319], [118], [FIN do broker],
  )),
  caption: [Fase 2: publicações no registo do pub1; linhas e publicações diferentes
    no registo do sub1; e, na captura, DELIVER enviados ao sub1, transmissões
    diferentes (`transmission_id`), ACK do sub1 que chegaram ao broker1 e quem
    fechou a sessão: o sub1 no fim da `duration`, ou o broker ao expulsá-lo.],
) <tab:f2-resultados>

#figure(
  placement: none,
  image("../figuras/ws-2.2-retransmissao.png", width: 100%),
  caption: [Ensaio 2.2: DELIVER (`94`) e ACK (`a0`) entre o broker1 e o sub1, com
    o tempo contado a partir do pacote 1474; os bytes 2–5 são o
    `transmission_id`. A preto, os dois DELIVER perdidos (`…157`, `…159`) e as
    suas repetições, 0,27 s depois; os do meio, já confirmados, não se repetem.],
) <fig:f2-retransmissao>

#figure(
  placement: none,
  image("../figuras/ws-2.4-expulsao.png", width: 100%),
  caption: [Ensaio 2.4: os últimos ACK do sub1 (`a0`) e o FIN com que o broker1
    fecha a sessão, 10,965 − 5,936 = 5,03 s depois do último ACK.],
) <fig:f2-expulsao>

== Vários subscritores e G2 (Fase 3) <sec:testes-fase3>

*Condições e carga.* Um broker, três publishers e seis subscribers. O pub1
publica 500 temperaturas em G1 e o pub2 500 humidades em G2, ambos a 40 por
segundo, e o pub3 250 partículas em G2, a 20 por segundo, todos durante os
mesmos 12,5 s. Os filtros dos subscribers (@tab:f3-subs) foram escolhidos para
que cada pedido do enunciado tenha um subscriber que o mostre. No 3.1 não há
perdas; no 3.2 há 10 % de perda nas duas pontas da L1; no 3.3 o sub6 é parado
por SIGSTOP durante 3 s. Captura no broker1; todos os processos terminaram com
código 0.

#figure(
  placement: none,
  text(size: 8pt, tabela((auto, 1fr, auto, auto, auto, auto, auto),
    ([Sub.], [Filtros (qos)], [Tópico], [Gar.], [3.1], [3.2], [3.3]),
    [sub1], [`north/*` (2)], [temperatura], [G1], [500 / 500], [500 / 618], [500 / 500],
    [], [], [humidade], [G2], [500 / 500], [500 / 500], [500 / 500],
    [sub2], [`north/*` (2), `north/station7/*` (1)], [temperatura], [G1], [500 / 500], [500 / 624], [500 / 500],
    [], [], [humidade], [G2], [500 / 500], [500 / 500], [500 / 500],
    [sub3], [`north/station7/temperature` (2)], [temperatura], [G1], [500 / 500], [500 / 629], [500 / 500],
    [sub4], [`south/*` (1)], [partículas], [G1], [250 / 250], [250 / 273], [250 / 250],
    [sub5], [`east/*` (2); `south/*` (2) dos 7 aos 12 s], [partículas], [G2], [100 / 100], [100 / 100], [100 / 100],
    [sub6], [humidade (2), partículas (2)], [humidade], [G2], [500 / 500], [500 / 500], [500 / 500],
    [], [], [partículas], [G2], [250 / 250], [250 / 250], [250 / 250],
  )),
  caption: [Fase 3: filtros de cada subscriber, garantia de cada entrega (o 1.º
    byte do DELIVER na captura) e, em cada ensaio, publicações diferentes / linhas
    no registo. O fluxo da temperatura é G1 e os da humidade e das partículas
    são G2; os tópicos que não aparecem não chegaram ao subscriber.],
) <tab:f3-subs>

*Registos* (@tab:f3-subs). Em todos os ensaios, cada subscriber registou
todas as publicações dos tópicos que pediu e nenhuma de outro tópico; o sub5
registou só as 100 partículas publicadas enquanto esteve subscrito. O sub2 tem
exatamente as mesmas linhas do sub1, uma por publicação, apesar dos dois filtros.
Com perdas (3.2), há linhas repetidas só nas entregas G1 (temperaturas e
partículas do sub4); nas G2 não há nenhuma. No sub5 perdeu-se uma partícula
enviada 62 ms antes do UNSUBSCRIBE, que o broker deixou de retransmitir por o
tópico ter sido cancelado (@sec:mecanismos). Nos 3 s em que o sub6 esteve parado
(3.3), o sub1 registou 240 linhas, o seu ritmo normal de 80 por segundo: um
subscriber parado não atrasa os outros.

*Captura.* A @fig:f3-fanout mostra o fan-out: cada PUBLISH dá origem a um
DELIVER por subscriber interessado, em menos de 2 ms, e o 1.º byte de cada um dá
a garantia da @tab:f3-subs. O sub2 recebe um só DELIVER por publicação, com a
garantia mais forte dos seus filtros sem passar a do fluxo. Na @fig:f3-sub5, o
sub5 só recebe DELIVER entre o SUBSCRIBE e o UNSUBSCRIBE de `south/*`. A
@fig:f3-g2 mostra o G2: enquanto o sub6 esteve parado, o broker enviou-lhe a
humidade 112 doze vezes; quando retomou, o sub6 confirmou seis cópias, e
registou-a uma só vez. Nessa paragem, o broker retransmitiu ao sub6 em rajadas,
até 55 DELIVER em 20 ms; ao retomar, o sub6 tratou de uma vez o que tinha em
fila, com 305 ACK em 100 ms, e não foi expulso (não há FIN do broker para ele).
Com perdas (3.2), chegaram ao broker 1391 PUBLISH para 1250 publicações. As
temperaturas repetidas (G1) foram entregues como novas transmissões, 559 para
cada subscriber; as humidades e partículas repetidas (G2) foram descartadas no
broker, e cada subscriber recebeu uma transmissão por publicação, repetida só
quando se perdia.

#figure(
  placement: none,
  image("../figuras/ws-3-fanout.png", width: 100%),
  caption: [Ensaio 3.1: a publicação 100 (bytes 9–12) de cada tópico. A preto,
    os PUBLISH do pub1, pub2 e pub3; a seguir a cada um, os DELIVER para os
    subscribers interessados (10.0.2.31–36 = sub1–sub6). O 1.º byte é o tipo e a
    garantia (`84`/`94` G1, `88`/`98` G2); o 14.º é o comprimento do tópico.],
) <fig:f3-fanout>

#figure(
  placement: none,
  image("../figuras/ws-3-sub5.png", width: 100%),
  caption: [Ensaio 3.1: o controlo do sub5 (SUBSCRIBE `38`, OK `50`,
    UNSUBSCRIBE `40`, BYE `70`) e os DELIVER G2 (`98`) que recebe. A preto, o
    SUBSCRIBE e o UNSUBSCRIBE de `south/*`; omitem-se os 95 DELIVER entre os
    pacotes 3531 e 7339.],
) <fig:f3-sub5>

#figure(
  placement: none,
  image("../figuras/ws-3-g2.png", width: 100%),
  caption: [Ensaio 3.3: a humidade 112 (`message_id` `00000070`) para o sub6,
    sempre com o mesmo `transmission_id` (`000000a8`). Doze DELIVER G2 (`98`), de
    250 em 250 ms, enquanto o sub6 está parado, e seis ACK (`a0`) quando retoma:
    chegaram-lhe pelo menos seis cópias, e registou uma.],
) <fig:f3-g2>

== Vários brokers (Fase 4) <sec:testes-fase4>

*Condições e carga.* Três brokers em linha (broker1 — broker2 — broker3), cada um
com a configuração dos seus vizinhos (`peer`). O pub1 e o pub2 ligam-se ao
broker1: 500 temperaturas `north` em G1 e 500 humidades em G2, a 40 por segundo,
e 250 temperaturas `south/station3` em G1, a 20 por segundo, que só o sub4 pede.
O pub3 liga-se ao broker3 e publica 250 partículas em G2. Os subscribers estão
nos três brokers (@tab:f4-entregas): o sub1 e o sub2 a dois brokers dos
publishers do `north`, o sub3 no do meio, e o sub4 a dois brokers do pub3. O sub2
só subscreve a humidade, por `at`, dos 7 aos 12 s. No 4.1 não há perdas; no 4.2
há 10 % de perda nas duas pontas da L2 e da L3, as ligações entre brokers.
Captura nos três brokers; todos os processos terminaram com código 0.

#figure(
  placement: none,
  text(size: 8pt, tabela((auto, auto, 1fr, auto, auto, auto, auto),
    ([Sub.], [Broker], [Filtros (qos)], [Tópico], [Gar.], [4.1], [4.2]),
    [sub1], [broker3], [`north/*` (2)], [temperatura `north`], [G1], [500 / 500], [500 / 623],
    [], [], [], [humidade], [G2], [500 / 500], [500 / 500],
    [sub2], [broker3], [`east/*` (2); humidade (2) dos 7 aos 12 s], [humidade], [G2], [199 / 199], [197 / 197],
    [sub3], [broker2], [`north/station7/temperature` (1)], [temperatura `north`], [G1], [500 / 500], [500 / 615],
    [sub4], [broker1], [`south/*` (2)], [partículas], [G2], [250 / 250], [250 / 250],
    [], [], [], [temperatura `south`], [G1], [250 / 250], [250 / 250],
  )),
  caption: [Fase 4: o broker e os filtros de cada subscriber, a garantia de cada
    entrega (1.º byte do DELIVER) e, em cada ensaio, publicações diferentes /
    linhas no registo.],
) <tab:f4-entregas>

*Registos* (@tab:f4-entregas). Em ambos os ensaios, cada subscriber recebeu todas
as publicações que pediu, incluindo as que vieram de dois brokers de distância,
nos dois sentidos: o sub1 as do broker1, o sub4 as do broker3. O sub2, que
subscreveu a humidade já com o sistema a correr, recebeu a partir daí, e só até
cancelar. Com perdas (4.2), há linhas repetidas só nas entregas G1; nas G2 não há
nenhuma, embora tenham chegado ao broker2 555 PUBLISH de humidade para 500
publicações. Um DELIVER enviado ao sub2 0,3 ms depois de o UNSUBSCRIBE chegar,
antes de o broker o tratar, não foi registado, porque o sub2 já tinha cancelado o
filtro.

*Captura.* Só há sessões entre vizinhos: nas capturas do broker1 e do broker3
não há nenhum pacote entre os dois, e na do broker2 o broker1 e o próprio broker2
abrem as sessões com o vizinho seguinte com um HELLO de papel 3 (@fig:f4-brokers).
Entre brokers, o TCP só leva a sessão (10 pacotes por ligação, com o HELLO e o
WELCOME); as publicações seguem em PUBLISH, confirmados por ACK, com um
`session_id` e um `transmission_id` de cada ligação e o mesmo `message_id` de
ponta a ponta. A @tab:f4-custo compara o que atravessou cada ligação com o
mínimo: no sentido do broker3 seguiram 1250 PUBLISH quando bastavam 1000, porque
o flooding também envia as 250 temperaturas `south`, que ninguém pediu do outro
lado; no sentido contrário seguiram só as partículas, sem nada devolvido ao
vizinho de onde veio (_split horizon_). Propagar as subscrições evitaria esses
250 PUBLISH e 250 ACK por ligação, à custa de levar cada SUBSCRIBE e UNSUBSCRIBE
entre brokers. Com perdas (4.2), cada ligação retransmitiu o que nela se perdeu:
o broker2 recebeu do broker1 1383 PUBLISH para 1250 publicações e enviou 1623 ao
broker3, e os ACK continuaram a confirmar cada um salto a salto. A @fig:f4-sub2
mostra a subscrição tardia do sub2, no broker3: o
primeiro DELIVER chega 24 ms depois do SUBSCRIBE, e depois do UNSUBSCRIBE não há
mais nenhum.

#figure(
  placement: none,
  tabela((auto, auto, auto, auto, auto),
    ([Sentido], [PUBLISH], [Necessários], [ACK de volta], [TCP]),
    [broker1 → broker2], [1250], [1000], [1250], [10 (ligação 1–2)],
    [broker2 → broker3], [1250], [1000], [1250], [10 (ligação 2–3)],
    [broker3 → broker2], [250], [250], [250], [],
    [broker2 → broker1], [250], [250], [250], [],
    [broker1 ↔ broker3], [0], [0], [0], [0],
  ),
  caption: [Ensaio 4.1: datagramas e pacotes de controlo em cada ligação entre
    brokers (captura do broker2; a última linha, das capturas do broker1 e do
    broker3). Necessários: as publicações de tópicos com algum interessado do
    outro lado da ligação.],
) <tab:f4-custo>

#figure(
  placement: none,
  image("../figuras/ws-4-brokers.png", width: 100%),
  caption: [Ensaio 4.1, captura do broker2. A preto, os HELLO com que o broker2
    e o broker1 abrem a sessão com o vizinho (papel `03`, porta de dados
    `1c8f` = 7311, nome), seguidos do WELCOME. Depois, a temperatura `south` 100
    (`…64`) e a `north` 101 (`…65`): ambas seguem para o broker3, e a `north` é
    também entregue ao sub3 (10.0.2.33).],
) <fig:f4-brokers>

#figure(
  placement: none,
  image("../figuras/ws-4-sub2.png", width: 100%),
  caption: [Ensaio 4.1, captura do broker3: o controlo do sub2 e os DELIVER G2
    (`98`) que recebe. A preto, o SUBSCRIBE e o UNSUBSCRIBE da humidade;
    omitem-se os 193 DELIVER entre os pacotes 1868 e 4388.],
) <fig:f4-sub2>
