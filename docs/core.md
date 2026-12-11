# Testes no CORE

Cada ensaio tem sempre os mesmos três passos:

1. **Arrancar** os processos, cada um na consola do seu nó (uma linha por nó).
2. **Esperar** que terminem; terminam sozinhos, sem Ctrl+C.
3. **Contar** o que cada subscriber recebeu, com os comandos da secção 4, e
   **tirar print** da consola com os comandos e o resultado.

| Fase | Nós usados | Ensaios |
| --- | --- | --- |
| 1 | broker1, pub1, sub1 | 1 publicação G1 e 1 G2 de ponta a ponta |
| 2 | broker1, pub1, sub1 | base, perdas, paragem curta e longa |
| 3 | broker1, pub1–3, sub1–6 | vários clientes, G2, filtros sobrepostos, perdas, paragem curta |
| 4 | broker1–3, pub1–3, sub1–4 | três brokers (flooding), perdas |

O que o enunciado pede no relatório em cada fase (Tabela 6) e onde se obtém:

| Fase | O relatório tem de ter | Ensaios que o mostram |
| --- | --- | --- |
| 1 | a arquitetura; `run.sh` de qualquer diretoria (mostrado no 2.1); porta de dados pelo SubControl; registos no formato e relógio certos | Fase 1 |
| 2 | campos e trocas; o mecanismo de fiabilidade; **os temporizadores com os valores e os testes que os põem à prova** | 2.1–2.4 |
| 3 | eliminação de duplicados; testes do **G2**, do **fan-out**, da **seletividade** e da **independência** das entregas; garantia de cada entrega; uma cópia com filtros sobrepostos | 3.1–3.3 |
| 4 | `at` durante a execução; subscritor a dois brokers de distância, incluindo subscrição tardia; **o que os brokers trocam e o custo de cada ligação** | 4.1–4.2 |

## 1. Topologia (uma vez)

4 routers (r1–r4), 5 switches (sw1–sw5), 3 PC publishers, 6 PC subscribers e
3 PC brokers, com os serviços por omissão dos routers (OSPF incluído).

| Ligação | Endereços /24 |
| --- | --- |
| sw1 ↔ r1 | r1=10.0.1.1; pub1–3=10.0.1.10–12 |
| sw2 ↔ r1 | r1=10.0.2.1; sub1–6=10.0.2.31–36 |
| sw3 ↔ r2 | r2=10.0.3.1; broker1=10.0.3.20 |
| sw4 ↔ r3 | r3=10.0.4.1; broker2=10.0.4.20 |
| sw5 ↔ r4 | r4=10.0.5.1; broker3=10.0.5.20 |
| L1: r1 ↔ r2 | r1=10.0.11.1; r2=10.0.11.2 |
| L2: r2 ↔ r3 | r2=10.0.12.1; r3=10.0.12.2 |
| L3: r3 ↔ r4 | r3=10.0.13.1; r4=10.0.13.2 |
| L4: r4 ↔ r1 | r4=10.0.14.1; r1=10.0.14.2 |

Guardar a sessão. Depois de a arrancar, esperar uns segundos pelo OSPF e
confirmar numa consola do pub1:

```sh
ping -c 2 10.0.3.20; ping -c 2 10.0.4.20; ping -c 2 10.0.5.20
```

**Print:** a topologia no CORE (`core-topologia.png`).

## 2. Antes de cada ensaio

Em **cada** consola que for usar, entrar na pasta do projeto (caminho absoluto):

```sh
cd /caminho/do/projeto
```

Numa consola qualquer, apagar os logs da fase (trocar o 3 pelo número da fase):

```sh
rm -f /tmp/tp2-f3-*.log
```

Numa consola extra do **broker** indicado na fase, arrancar a captura (trocar o
nome do ficheiro em cada ensaio) e só a parar com Ctrl+C no fim de tudo:

```sh
tcpdump -i any -nn -w /tmp/tp2-f3-base.pcap 'tcp port 7310 or udp port 7311'
```

## 3. Arrancar

Ordem: **captura → brokers → subscribers → publishers**, tudo em menos de ~10 s.
Em cada nó, a mesma linha, só mudando o papel, o `--id` e a fase:

```sh
./run.sh broker     --id broker1 --config "$PWD/configs/core/fase3/broker1.conf"
./run.sh subscriber --id sub1    --config "$PWD/configs/core/fase3/sub1.conf"
./run.sh publisher  --id pub1    --config "$PWD/configs/core/fase3/pub1.conf"
```

Os programas não escrevem nada no terminal; cada um escreve o seu log em
`/tmp/tp2-f<fase>-<id>.log`. Os publishers começam 5 s depois de se ligarem e
publicam durante 30 s; os brokers são os últimos a terminar.

## 4. Contar (no fim de cada ensaio)

Cada linha de um log é uma publicação: `hora  id  tópico  message_id`.

**Quantas foram publicadas** (uma linha por publicação, no publisher):

```sh
wc -l /tmp/tp2-f3-pub*.log
```

**Quantas linhas o subscriber escreveu, por tópico** (inclui duplicados):

```sh
cut -d' ' -f3 /tmp/tp2-f3-sub1.log | sort | uniq -c
```

**Quantas publicações diferentes recebeu, por tópico:**

```sh
cut -d' ' -f3,4 /tmp/tp2-f3-sub1.log | sort -u | cut -d' ' -f1 | uniq -c
```

Como ler:

- **diferentes = publicadas** nesse tópico → não falta nenhuma ✔
- **linhas > diferentes** → houve duplicados: permitidos em G1, **nunca** em G2
- **aparece um tópico que ele não pediu** → erro

**Print:** a consola com estes comandos e o resultado, uma por subscriber (ou
várias na mesma consola, se couberem).

## 5. Perdas e paragens

**Perdas de 10 %:** no CORE, duplo clique na ligação indicada, pôr *loss* = 10 %
e aplicar. Confirmar com `ping -c 20` entre os dois lados (devem perder-se
alguns). **Print:** a janela da ligação (`core-perdas.png`). No fim, repor 0 %.

**Parar um processo (SIGSTOP)**, numa consola extra do mesmo nó, uns 10 s depois
de arrancar os publishers (já há publicações a passar). Exemplo, sub6 parado 3 s:

```sh
date +%s%3N; pkill -STOP -f fase3/sub6.conf; sleep 3; pkill -CONT -f fase3/sub6.conf; date +%s%3N
```

Os dois `date` mostram a hora da paragem e do regresso no mesmo relógio da
1.ª coluna dos logs (milissegundos Unix). Na Fase 2 há também uma paragem de 2 s
e outra de 8 s (trocar o `sleep 3`).

## 6. Fase 1 — uma publicação de ponta a ponta

Nós: broker1, sub1, pub1. Captura no **broker1** (`tp2-f1-base.pcap`).
O pub1 publica 1 temperatura (G1) e 1 humidade (G2); o sub1 pede
`north/station7/*` em G2. O ensaio dura ~40 s.

No fim:

```sh
cat /tmp/tp2-f1-pub1.log /tmp/tp2-f1-sub1.log
date +%s%3N
```

Esperado: 2 linhas no pub1, as mesmas 2 (tópico e `message_id`) no sub1, no
formato `hora id tópico message_id`. O `date` mostra a hora atual em
milissegundos Unix: tem de ser parecida com a 1.ª coluna dos logs (é o relógio
do sistema, como o enunciado pede).

Na captura, o **WELCOME** (`20`) leva a porta de dados do broker: depois do
`session_id` aparecem os bytes `1c 8f` = 7311. É assim que os clientes a
recebem pelo SubControl.

**Prints:** a consola com o `cat` e o `date`; no Wireshark, a sequência completa
(`ws-f1-sequencia.png`) e um PUBLISH selecionado com os bytes
(`ws-f1-publish.png`). Ver a secção 10.

## 7. Fase 2 — G1 com perdas e expulsão

Nós: broker1, sub1, pub1. Captura no **broker1**, um ficheiro por ensaio. O pub1
publica 500 temperaturas G1 (40 por segundo, durante 12,5 s); o sub1 pede-as em G1.

**Arranque a partir de outra diretoria** (requisito da Fase 1, mostrado aqui).
No ensaio 2.1, lançar o **sub1** a partir de `/tmp`, com o caminho completo, e
tirar print (`f2-outra-diretoria.png`):

```sh
cd /tmp
/media/sf_CC1/CC-26-27-BBB/run.sh subscriber --id sub1 --config /media/sf_CC1/CC-26-27-BBB/configs/core/fase2/sub1.conf
```

| Ensaio | Como | Resultado esperado no sub1 |
| --- | --- | --- |
| 2.1 Base | sem perdas | 500 linhas, 500 diferentes |
| 2.2 Perdas | 10 % na **L1** | 500 diferentes; linhas ≥ 500 (G1 pode ter duplicados) |
| 2.3 Paragem curta | `pkill -STOP -f fase2/sub1.conf`, 2 s | 500 diferentes; não é expulso |
| 2.4 Paragem longa | o mesmo, 8 s | o broker expulsa-o ao fim de 5 s; o sub1 termina logo que retoma; menos de 500; nada publicado depois da expulsão (ver abaixo) |

Os ensaios põem à prova os **temporizadores** do mecanismo de fiabilidade:
retransmissão de 250 ms (2.2) e `evict_after` de 5 s (2.3 e 2.4). Medir na captura:

- **2.2, retransmissão:** clicar num DELIVER repetido e no original (mesmo
  `transmission_id`): a diferença de tempo é ~0,25 s. A print tem de mostrar
  também **o que está entre os dois**: os DELIVER seguintes continuam a sair e a
  ser confirmados (vários em trânsito, sem esperar pelo perdido) e só o perdido
  é repetido (selective repeat). Filtrar `data.data[1:4] == <id>` para achar os
  dois, anotar o n.º do primeiro, mudar o filtro para
  `ip.addr == 10.0.2.31 && udp`, ir a esse pacote (Ctrl+G) e pôr Ctrl+T nele.
- **2.4, expulsão:** o tempo entre o último ACK do sub1
  (`ip.src == 10.0.2.31 && data.data[0] == a0`) e o FIN do broker para ele é ~5 s,
  "nem antes nem muito depois", como diz o enunciado.

**2.4, nada publicado depois da expulsão.** O enunciado exige que um subscriber
expulso não entregue nada publicado depois de a sessão ser fechada. Ver qual foi
a última publicação que o sub1 escreveu e quando foi publicada:

```sh
tail -n 1 /tmp/tp2-f2-sub1.log                 # a última: hora, id, tópico, message_id
grep " <message_id>$" /tmp/tp2-f2-pub1.log     # trocar pelo message_id de cima
```

A hora do `grep` (quando foi publicada) tem de ser anterior à paragem + 5 s
(hora do 1.º `date` + 5000).

**Prints:** as contagens de cada ensaio; no Wireshark, uma retransmissão do 2.2
(`ws-2.2-retransmissao.png`) e o FIN do broker para o sub1 no 2.4
(`ws-2.4-expulsao.png`).

## 8. Fase 3 — vários publishers e subscribers

Nós: broker1, pub1–3, sub1–6. Captura no **broker1**. Corre-se tudo com o
script `fase3.sh` (na pasta `CC1`, fora do projeto): `sudo ./fase3.sh`, ~2 min.
Os publishers publicam durante 12,5 s, a começar 2 s depois de se ligarem.

| Nó | O que faz |
| --- | --- |
| pub1 | `north/station7/temperature`, G1, 500 (40/s) |
| pub2 | `north/station7/humidity`, G2, 500 (40/s) |
| pub3 | `south/station1/particles`, G2, 250 (20/s) |
| sub1 | `north/*` G2 |
| sub2 | `north/*` G2 **e** `north/station7/*` G1 (dois filtros que apanham o mesmo) |
| sub3 | `north/station7/temperature` G2 (o fluxo é G1, fica G1) |
| sub4 | `south/*` G1 (o fluxo é G2, fica G1) |
| sub5 | `east/*` (não existe); aos 7 s pede `south/*`, aos 12 s cancela |
| sub6 | humidade e partículas, G2 (usado nas paragens) |

Esperado (diferentes por tópico):

| Subscriber | Temperatura | Humidade | Partículas | Duplicados |
| --- | --- | --- | --- | --- |
| sub1 | 500 | 500 | — | só na temperatura |
| sub2 | 500 | 500 | — | igual ao sub1: **uma** linha por publicação, apesar dos dois filtros |
| sub3 | 500 | — | — | permitidos |
| sub4 | — | — | 250 | permitidos |
| sub5 | — | — | ≈ 100 (só as dos 5 s em que estava subscrito) | 0 |
| sub6 | — | 500 | 250 | **0, sempre** |

| Ensaio | Como | Resultado esperado |
| --- | --- | --- |
| 3.1 Base | sem perdas | tabela acima |
| 3.2 Perdas | 10 % na **L1** | tabela acima; duplicados só na temperatura e no sub4 |
| 3.3 Paragem curta | `pkill -STOP -f fase3/sub6.conf`, 3 s | sub6 completo, 0 duplicados; os outros completos |

Para ver todos os subscribers numa só print:

```sh
for s in 1 2 3 4 5 6; do echo "== sub$s"; cut -d' ' -f3,4 /tmp/tp2-f3-sub$s.log | sort -u | cut -d' ' -f1 | uniq -c; done
```

O que cada coisa pedida no enunciado prova, e onde:

| Pedido | Como se mostra |
| --- | --- |
| **G2** sem duplicados | 3.2 (com perdas, há retransmissões): sub6 com 0 duplicados, enquanto a temperatura (G1) tem alguns |
| **Fan-out** | a mesma humidade chega ao sub1, sub2 e sub6: na captura, o mesmo `message_id` em três DELIVER, com `transmission_id` diferentes |
| **Seletividade** | sub4 só tem partículas; sub5 nada fora da janela 7–12 s (captura: DELIVER para 10.0.2.35 só entre o SUBSCRIBE e o UNSUBSCRIBE) |
| **Independência** | 3.3: enquanto o sub6 está parado, os outros continuam ao mesmo ritmo (comando abaixo) |
| **Garantia de cada entrega** | captura: DELIVER para o sub3 e o sub4 com `94` (G1); para o sub2, temperatura `94` e humidade `98` |
| **Uma cópia com filtros sobrepostos** | sub2 com as mesmas contagens do sub1; na captura, o mesmo número de DELIVER para os dois |

**Independência.** Com as duas horas escritas pelo `date` na paragem (`INICIO` e
`FIM`), contar quantas linhas o sub1 escreveu nesse intervalo:

```sh
awk -v a=INICIO -v b=FIM '$1 >= a && $1 <= b' /tmp/tp2-f3-sub1.log | wc -l
```

O sub1 recebe 80 por segundo (40 temperaturas + 40 humidades), por isso em 3 s
devem ser ≈ 240: não abrandou por causa do sub6. O script faz esta conta sozinho.

DELIVER para o sub1 e o sub2 na captura (devem ser iguais):

```sh
tcpdump -nn -r /tmp/tp2-f3-base.pcap 'dst 10.0.2.31 and udp[8] & 0xf0 = 0x90' | wc -l
tcpdump -nn -r /tmp/tp2-f3-base.pcap 'dst 10.0.2.32 and udp[8] & 0xf0 = 0x90' | wc -l
```

**Prints:** as contagens; no Wireshark, os DELIVER para o sub5 só entre o
SUBSCRIBE e o UNSUBSCRIBE dele (`ws-3-sub5.png`) e o mesmo `message_id` a ir para
vários subscribers (`ws-3-fanout.png`).

## 9. Fase 4 — três brokers (flooding)

Nós: broker1–3, pub1–3, sub1–4. Corre-se tudo com o script `fase4.sh` (na pasta
`CC1`, fora do projeto): `sudo ./fase4.sh`, ~1,5 min. Captura nos **três**
brokers. O broker1 abre a sessão com o broker2 e o broker2 com o broker3 (o de
menor IP abre); se o vizinho ainda não estiver à escuta, tenta de 100 em 100 ms.

| Nó | Ligado a | O que faz |
| --- | --- | --- |
| pub1 | broker1 | `north/station7/temperature` G1, 500 (40/s), **e** `south/station3/temperature` G1, 250 (20/s) |
| pub2 | broker1 | `north/station7/humidity` G2, 500 (40/s) |
| pub3 | broker3 | `south/station1/particles` G2, 250 (20/s) |
| sub1 | broker3 | `north/*` G2 |
| sub2 | broker3 | `east/*`; aos 7 s pede a humidade, aos 12 s cancela |
| sub3 | broker2 | `north/station7/temperature` G1 |
| sub4 | broker1 | `south/*` G2 |

Esperado (diferentes por tópico):

| Subscriber | O que deve ter |
| --- | --- |
| sub1 | temperatura 500 (G1), humidade 500 (G2) |
| sub2 | humidade ≈ 200 (só as dos 5 s em que estava subscrito) |
| sub3 | temperatura 500 |
| sub4 | partículas 250 (G2), `south/station3/temperature` 250 (G1) |

| Ensaio | Como | Resultado esperado |
| --- | --- | --- |
| 4.1 Base | sem perdas | tabela acima |
| 4.2 Perdas | 10 % na **L2** e na **L3** (as ligações entre brokers) | tabela acima; duplicados só nos tópicos G1 |

O que cada pedido do enunciado prova, e onde (o script mostra tudo):

| Pedido | Como se mostra |
| --- | --- |
| Sessão só com os vizinhos | captura do broker1: 0 pacotes com o broker3 (e vice-versa); captura do broker2: HELLO com papel 3 do broker1 e para o broker3 |
| Subscriber a dois brokers de distância | sub1 (broker3) recebe do pub1/pub2 (broker1); sub4 (broker1) recebe do pub3 (broker3) |
| Subscrição e cancelamento durante a execução, num broker distante | sub2 (broker3): DELIVER só entre o SUBSCRIBE e o UNSUBSCRIBE |
| Garantia pedida | 1.º byte dos DELIVER; 4.2 com perdas entre brokers |
| Custo de cada ligação, comparado com o mínimo | captura do broker2, por sentido (tabela abaixo) |

Custo por ligação no 4.1 (captura do broker2). Os ACK vão no sentido contrário,
um por cada PUBLISH recebido:

| Sentido | PUBLISH | Mínimo necessário | ACK de volta |
| --- | --- | --- | --- |
| broker1 → broker2 | 1250 | 1000 | 1250 |
| broker2 → broker3 | 1250 | 1000 | 1250 |
| broker3 → broker2 | 250 | 250 | 250 |
| broker2 → broker1 | 250 | 250 | 250 |

As 250 a mais são o `south/station3/temperature`: só o sub4 (no broker1) o
pede, mas com flooding atravessa a linha toda. É este o custo do flooding. Do
broker2 para o broker1 só seguem partículas: o broker2 não devolve ao broker1 o
que veio dele (split horizon). No TCP entre brokers só há a sessão (ligação,
HELLO, WELCOME e o fecho), porque com flooding as subscrições não saem do broker
onde foram feitas.

## 10. Wireshark

Copiar o `.pcap` para fora do CORE e abrir no Wireshark. O Wireshark não conhece
o protocolo: mostra os bytes como *Data*. O **1.º byte** diz o tipo:

| 1.º byte | Mensagem | Filtro |
| --- | --- | --- |
| `10` `20` | HELLO, WELCOME | `tcp.port == 7310` |
| `34`/`38` `40` `50` `70` | SUBSCRIBE G1/G2, UNSUBSCRIBE, OK, BYE | `tcp.port == 7310` |
| `84`/`88` | PUBLISH G1/G2 | `udp && (data.data[0] == 84 \|\| data.data[0] == 88)` |
| `94`/`98` | DELIVER G1/G2 | `udp && (data.data[0] == 94 \|\| data.data[0] == 98)` |
| `a0` | ACK | `udp && data.data[0] == a0` |

Juntar `&& ip.addr == 10.0.2.35` para ver só um nó. O que procurar:

- **Fase 1:** ligação TCP, HELLO, WELCOME (com a porta de dados) e só depois
  UDP; o `message_id` e o tópico são iguais no PUBLISH e no DELIVER.
- **2.2:** o mesmo datagrama repetido ~250 ms depois (mesmo `transmission_id`),
  **só esse** e não os que vinham a seguir; e vários enviados antes de chegarem
  os ACK.
- **2.4:** ~5 s entre o último ACK do sub1 e o FIN do broker; depois disso,
  nenhum DELIVER para ele.
- **Fase 3:** os pontos da tabela da secção 8 (sub5, fan-out, garantias, sub2).
- **Fase 4:** o que passa entre brokers (só PUBLISH e ACK no UDP, só a sessão no
  TCP) e as contagens da secção 9.

## 11. Guardar os resultados

Depois de cada ensaio, antes do seguinte (os logs são reescritos):

```sh
mkdir -p ~/tp2-resultados/f3-base && cp /tmp/tp2-f3-* ~/tp2-resultados/f3-base/
```

No fim, passar `~/tp2-resultados/` para `Relatório/dados/` e as prints para
`Relatório/figuras/`.
