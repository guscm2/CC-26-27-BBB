# Preparação e demonstração CORE

Procedimento para construir a topologia do enunciado (§5.1) no CORE da VM, correr
os ensaios e guardar logs e capturas para o relatório. Construir e guardar a sessão
na versão de CORE instalada na VM.

## 1. Construir a topologia oficial

Criar 4 nós router (r1–r4), 5 switches (sw1–sw5), 3 PC publishers,
6 PC subscribers e 3 PC brokers. Usar os serviços por omissão dos routers,
incluindo OSPF. Nas Fases 1 a 3 só broker1 executa a aplicação; na Fase 4 correm os
três brokers. Manter sempre toda a topologia.

| Switch / ligação | Nós e endereços /24 |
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

Confirmar gateways dos PC na respetiva interface .1 do router; não substituir
o OSPF por rotas estáticas entre routers. Esperar convergência e guardar a sessão.
Verificar nas consolas CORE (o caminho entre clientes e broker1 deve usar L1):

```sh
# pub1 e sub1
ip -br address
ip route
ping -c 3 10.0.3.20
traceroute 10.0.3.20
# broker1
ping -c 3 10.0.1.10
ping -c 3 10.0.2.31
```

## 2. Preparar execução e captura

Confirmar `python3 --version` (3.10+) e acesso à mesma cópia do projeto nos nós.
Definir em cada terminal `PROJECT` com o caminho absoluto real do projeto.
Não executar todos os papéis no terminal da VM: cada um corre no seu nó CORE.
Os exemplos usam logs em /tmp, diretoria existente; preservar os logs entre ensaios.

Iniciar a captura **antes** das aplicações, numa consola adicional do broker1:

```sh
tcpdump -i any -nn -s 0 -U -w /tmp/tp2-baseline.pcap 'tcp port 7310 or udp port 7311'
```

Em três consolas, broker1, sub1, pub1, por esta ordem e sem demoras longas:

```sh
# broker1
"$PROJECT/run.sh" broker --id broker1 --config "$PROJECT/configs/core/broker1.conf"
# sub1
"$PROJECT/run.sh" subscriber --id sub1 --config "$PROJECT/configs/core/subscriber1.conf"
# pub1
"$PROJECT/run.sh" publisher --id pub1 --config "$PROJECT/configs/core/publisher1.conf"
```

O publisher espera 5 s depois da sessão, publica 800 mensagens a 20/s, e dispõe de
10 s de drain. Subscriber e broker terminam aos 65 e 70 s. Não há stdout normal.
Para mostrar só uma publicação, copiar publisher1.conf para um caminho absoluto
em /tmp e mudar `count=800` para `count=1`; não alterar as chaves obrigatórias.
Para testar outras portas, mudar as duas no broker e só `broker_control` nos clientes.

Durante a execução, `tail -n 3 /tmp/tp2-sub1.log` demonstra flush imediato. Comparar
as duas cópias dos logs depois de todos terminarem; se /tmp for privado por nó,
copiar para uma diretoria comum da VM antes de comparar:

```sh
# pares "tópico message_id" de cada log, sem repetições
awk '{print $3, $4}' /tmp/tp2-pub1.log | sort -u > /tmp/pub.ids
awk '{print $3, $4}' /tmp/tp2-sub1.log | sort -u > /tmp/sub.ids
wc -l < /tmp/pub.ids                 # publicações
comm -3 /tmp/pub.ids /tmp/sub.ids    # vazio = nenhuma em falta nem inesperada
# linhas repetidas no log do subscriber (permitidas em G1, têm de ser 0 em G2)
awk '{print $3, $4}' /tmp/tp2-sub1.log | sort | uniq -d | wc -l
```

Neste cenário sub1 subscreve o único tópico do publisher. Resultado esperado:
800 publicações, nenhuma em falta ou inesperada. Em G1 é permitido haver mais de
800 linhas de entrega; não deduplicar o log original.

## 3. Perdas e retransmissões

Reiniciar as aplicações para cada ensaio. Na configuração de L1 do CORE aplicar
10% de perda nas duas direções; verificar que a definição foi aplicada. Não
introduzir perdas em todas as interfaces nem alterar a topologia. Esperar novamente
pela conectividade. Repetir carga e captura, com nome `tp2-loss.pcap`.

Alternativa nas consolas r1 e r2, apenas se a VM permitir `tc`: identificar com
`ip -br address` a interface ligada a 10.0.11.0/24, guardar `tc qdisc show dev ...`
e aplicar em **ambas** as pontas da L1 (substituir o nome real):

```sh
L1_IF=nome_real_da_interface
tc qdisc show dev "$L1_IF"
tc qdisc replace dev "$L1_IF" root netem loss 10%
```

Não combinar esta alternativa com perdas configuradas na GUI. Depois do ensaio,
restaurar a configuração anterior da ligação; reiniciar a sessão CORE guardada é
uma forma de restaurar integralmente as definições. Voltar a testar conectividade.

Esperado: conjunto de publicações entregue por completo enquanto há tempo de
execução, retransmissões com mesmos IDs e possíveis duplicados. A perda aleatória
pode não perder especificamente um ACK numa execução curta: repetir o ensaio ou
aumentar a carga se for preciso mostrar esse caso na captura.

## 4. SIGSTOP/SIGCONT e evict_after=5

Fazer ensaios separados, inicialmente sem perda aleatória. Em bash interativo no
sub1, ativar job control para isolar o grupo que o avaliador suspenderá:

```sh
set -m
"$PROJECT/run.sh" subscriber --id sub1 --config "$PROJECT/configs/core/subscriber1.conf" &
sub_pid=$!
ps -o pid,pgid,stat,args -p "$sub_pid"
```

Confirmar PGID igual a `sub_pid`. O run.sh usa exec e não cria sessões/grupos novos.
Arrancar o publisher noutra consola e esperar que apareçam entregas. Na consola sub1:

```sh
# Ensaio curto, durante as publicações
kill -STOP -- "-$sub_pid"
sleep 2
kill -CONT -- "-$sub_pid"
wait "$sub_pid"
```

Esperado: mantém TCP, recupera todos os IDs em falta, pode registar duplicados e
continua a receber. Comparar logs no fim. Noutro ensaio, substituir `sleep 2` por
`sleep 8`. Havendo pendentes, o broker deve fechar TCP cerca de 5 s após deixar de
receber ACKs, parar os DELIVER e descartar a fila. Ao retomar, o subscriber termina.
Confirmar na captura que nenhuma publicação gerada após o fecho foi entregue;
não exigir igualdade com as 800 publicações nesse ensaio de expulsão.

Testar também subscriber sem publicações durante mais de 5 s: não deve ser expulso.
Depois arrancar o publisher e verificar que começa a receber. Enviar SIGTERM numa
execução separada confirma fecho rápido; as execuções normais devem terminar por si.

## 5. O que mostrar na captura e guardar

Parar tcpdump com Ctrl+C para fechar o ficheiro e abrir no Wireshark. Filtros de
visualização: `tcp.port == 7310`, `udp.port == 7311` ou `tcp.flags.fin == 1`.
Não há dissector personalizado: usar Follow TCP Stream e os bytes descritos em
`docs/protocol.md`; uma mensagem TCP pode atravessar vários segmentos.

- HELLO (tipo 1), WELCOME (2) completo antes do primeiro UDP do cliente;
  porta 7311 (`1c 8f`) nos dois bytes após os quatro bytes de sessão do WELCOME.
- SUBSCRIBE (3) e OK (5); PUBLISH (8), DELIVER (9), ACK (10).
- Dois cabeçalhos. TCP (SubControl, 7 B): byte 0 = tipo e qos, bytes 1–2 =
  comprimento do corpo, bytes 3–6 = transmission_id. UDP (EventCast, 9 B): byte 0 =
  tipo e qos (`88` PUBLISH G2, `84` PUBLISH G1, `98`/`94` DELIVER, `a0` ACK),
  bytes 1–4 = transmission_id, bytes 5–8 = session_id. Um ACK tem só 9 bytes.
  Ver os exemplos byte a byte em [protocol.md](protocol.md).
- Session ID muda no salto do broker; tópico/message_id permanecem iguais.
- Repetições a aproximadamente 250 ms, ACK associado ao txid correto,
  várias publicações antes de terminar a confirmação de todas.
- FIN do broker no ensaio de expulsão; nenhum DELIVER posterior para a sessão.

Guardar sessão CORE, versão da VM/Python/CORE, configurações exatas, condições de
perda, comandos, horários de STOP/CONT, ambos os logs e capturas baseline/perda/
suspensão curta/longa. Capturar também L1 permite ver perdas por comparação com
a captura no broker. A captura no broker, sozinha, não localiza todos os descartes.

## 6. Fase 3 — vários publishers, subscribers e G2

As configurações estão em `configs/core/fase3/`; o broker continua a usar
`configs/core/broker1.conf` (`duration = 70`, `evict_after = 5`). Os publishers
começam 5 s depois da sessão e publicam durante cerca de 20 s.

| Nó | IP | Configuração | O que faz |
| --- | --- | --- | --- |
| pub1 | 10.0.1.10 | `publisher1.conf` | `north/station7/temperature`, G1, 400 a 20/s |
| pub2 | 10.0.1.11 | `publisher2.conf` | `north/station7/humidity`, G2, 400 a 20/s |
| pub3 | 10.0.1.12 | `publisher3.conf` | `south/station1/particles`, G2, 200 a 10/s |
| sub1 | 10.0.2.31 | `subscriber1.conf` | `north/*` G2 |
| sub2 | 10.0.2.32 | `subscriber2.conf` | `north/*` G2 **e** `north/station7/*` G1 (filtros sobrepostos) |
| sub3 | 10.0.2.33 | `subscriber3.conf` | `north/station7/temperature` G2 (num fluxo G1) |
| sub4 | 10.0.2.34 | `subscriber4.conf` | `south/*` G1 (num fluxo G2) |
| sub5 | 10.0.2.35 | `subscriber5.conf` | `east/*` G2 (nada); `at = 12` subscreve `south/*`, `at = 18` cancela |
| sub6 | 10.0.2.36 | `subscriber6.conf` | humidade e partículas, G2 (usar nos ensaios SIGSTOP) |

Ordem: captura no broker1, broker1, os seis subscribers e depois os três publishers,
sem demoras longas (o `start_after` de 5 s dá tempo para todos subscreverem). Cada
processo corre no seu nó, por exemplo:

```sh
"$PROJECT/run.sh" subscriber --id sub2 --config "$PROJECT/configs/core/fase3/subscriber2.conf"
"$PROJECT/run.sh" publisher  --id pub3 --config "$PROJECT/configs/core/fase3/publisher3.conf"
```

### Resultado esperado

| Subscriber | Publicações únicas | Garantia efetiva | Duplicados no log |
| --- | --- | --- | --- |
| sub1 | 800 (400 temperatura + 400 humidade) | temperatura G1, humidade G2 | só de temperatura |
| sub2 | 800, **uma linha por chegada** apesar dos dois filtros | igual a sub1 | só de temperatura |
| sub3 | 400 (temperatura) | G1 (o fluxo é G1) | permitidos |
| sub4 | 200 (partículas) | G1 (a subscrição é G1) | permitidos |
| sub5 | só partículas publicadas entre ~12 e ~18 s do seu arranque (≈ 60); nada antes nem depois | G2 | nenhum |
| sub6 | 600 (400 humidade + 200 partículas) | G2 | **nenhum** |

Comparar cada subscriber só com os tópicos que pediu (copiar os logs para uma
diretoria comum antes):

```sh
cat /tmp/tp2-publisher*.log | awk '{print $3, $4}' | sort -u > /tmp/pub.ids
awk '{print $3, $4}' /tmp/tp2-subscriber1.log | sort -u > /tmp/s1.ids
grep '^north/' /tmp/pub.ids | comm -3 - /tmp/s1.ids          # vazio = exatamente o que pediu
awk '{print $3, $4}' /tmp/tp2-subscriber6.log | sort | uniq -d | wc -l   # G2: tem de dar 0
```

Padrões para os outros: sub2 `^north/`; sub3 `^north/station7/temperature `;
sub4 `^south/`; sub6 `^(north/station7/humidity|south/station1/particles) `
(com `grep -E`).

### Ensaios e capturas

1. **Baseline** sem perdas e **10 % de perda na L1** (secção 3): os resultados da
   tabela mantêm-se; com perda aparecem duplicados só onde a garantia efetiva é G1.
2. **SIGSTOP de 3 s no sub6** durante as publicações: recupera tudo sem duplicados;
   os outros subscribers não abrandam.
3. **SIGSTOP de 8 s no sub6**: é expulso ao fim de 5 s sem ACKs; os outros recebem tudo.

Na captura do broker1 mostrar: um só DELIVER por publicação para 10.0.2.32 (sub2,
filtros sobrepostos); nenhum datagrama para 10.0.2.35 (sub5) fora da janela 12–18 s;
DELIVERs para os outros subscribers a continuar enquanto o sub6 está parado; e, no
sub6, o mesmo `message_id` a chegar com `transmission_id` diferente de um DELIVER
para outro subscriber.

Este cenário foi corrido em localhost com estas mesmas configurações (só os
endereços e os caminhos dos logs trocados), com 10 % de perda em todos os processos
e SIGSTOP de 3 s no sub6: todos os subscribers receberam exatamente o esperado e
não houve duplicados em G2. Não substitui o ensaio no CORE.

## 7. Fase 4 — três brokers

As configurações estão em `configs/core/fase4/`. Os brokers formam a linha
broker1 — broker2 — broker3 através das chaves `peer`; pela regra do protocolo
(o de IP menor abre a sessão), o broker1 liga-se ao broker2 e o broker2 ao broker3.

| Nó | Configuração | Liga-se a | O que faz |
| --- | --- | --- | --- |
| broker1 (10.0.3.20) | `broker1.conf` | — | `peer` = broker2 |
| broker2 (10.0.4.20) | `broker2.conf` | — | `peer` = broker1 e broker3 |
| broker3 (10.0.5.20) | `broker3.conf` | — | `peer` = broker2 |
| pub1 | `publisher1.conf` | broker1 | `north/station7/temperature`, G1, 400 a 20/s |
| pub2 | `publisher2.conf` | broker1 | `north/station7/humidity`, G2, 400 a 20/s |
| pub3 | `publisher3.conf` | broker3 | `south/station1/particles`, G2, 200 a 10/s |
| sub1 | `subscriber1.conf` | broker3 | `north/*` G2 — a dois brokers de distância |
| sub2 | `subscriber2.conf` | broker3 | `east/*`; `at = 12` subscreve a humidade, `at = 18` cancela |
| sub3 | `subscriber3.conf` | broker2 | temperatura G1 — subscriber no broker do meio |
| sub4 | `subscriber4.conf` | broker1 | `south/*` G2 — sentido inverso, recebe do broker3 |

Ordem: capturas, os três brokers, os subscribers e por fim os publishers. Os
brokers podem arrancar por qualquer ordem: quem abre a sessão volta a tentar a cada
100 ms até o vizinho responder.

### Resultado esperado

| Subscriber | Publicações únicas | Duplicados no log |
| --- | --- | --- |
| sub1 | 800 (temperatura e humidade, vindas do broker1) | só de temperatura (G1) |
| sub2 | só humidade publicada entre ~12 e ~18 s do seu arranque (≈ 120) | nenhum |
| sub3 | 400 (temperatura) | permitidos (G1) |
| sub4 | 200 (partículas, vindas do broker3) | nenhum (G2) |

Para cada um, comparar com os logs dos publishers como na secção 6.

### Ensaios

1. **Baseline** e **10 % de perda** nas ligações L2 e L3 (entre os brokers).
2. **Subscrição tardia:** verificar que o sub2 só recebe humidade na janela das ações
   `at`, embora o publisher esteja no broker1, a dois brokers de distância.
3. **Falha do broker do meio:** SIGSTOP ao broker2 durante 2 s (recupera tudo) e
   durante 8 s (as sessões com ele são fechadas por falta de ACKs e as publicações
   pendentes para ele perdem-se; ao retomar, o broker1 volta a ligar-se e as
   publicações seguintes voltam a chegar).

### Medir o custo de cada ligação (relatório, §8.2)

Capturar em cada broker e contar, por par de brokers, os datagramas e os pacotes de
controlo:

```sh
# no broker2: tudo o que passa nas suas duas ligações entre brokers
tcpdump -i any -nn -w /tmp/tp2-b2.pcap 'host 10.0.3.20 or host 10.0.5.20'
# depois, por ligação e por plano
tcpdump -nn -r /tmp/tp2-b2.pcap 'udp and host 10.0.3.20' | wc -l   # dados broker1 ↔ broker2
tcpdump -nn -r /tmp/tp2-b2.pcap 'tcp and host 10.0.3.20' | wc -l   # controlo broker1 ↔ broker2
tcpdump -nn -r /tmp/tp2-b2.pcap 'udp and host 10.0.5.20' | wc -l   # dados broker2 ↔ broker3
```

**Tráfego esperado com flooding:** cada publicação atravessa **todas** as ligações
da linha, uma vez em cada, haja ou não interessados do outro lado. Neste cenário,
sem perdas: broker1 → broker2 e broker2 → broker3 levam 800 PUBLISH cada
(temperatura e humidade); broker3 → broker2 e broker2 → broker1 levam 200
(partículas); cada PUBLISH tem o seu ACK. No controlo, entre brokers, só há o
HELLO/WELCOME de cada sessão: as subscrições não saem do broker onde foram feitas.
Com perdas, a diferença são as retransmissões.

Neste cenário o flooding coincide com o mínimo necessário, porque todos os tópicos
publicados têm interessados do outro lado de cada ligação. Para mostrar o custo do
flooding, basta acrescentar um publisher de um tópico que ninguém subscreve (por
exemplo `west/station1/wind` no broker1): as suas publicações atravessam na mesma
as duas ligações até ao broker3.

O flooding foi testado em localhost com três brokers em linha (endereços e portas
trocados), com 10 % de perda em todos os processos e com o broker do meio parado
8 s: todos os subscribers receberam o esperado, sem duplicados em G2, e cada
publicação atravessou cada ligação uma vez. Não substitui o ensaio no CORE.

## 7. Fase 4 — três brokers

As configurações estão em `configs/core/fase4/`. Os brokers formam a linha
broker1 — broker2 — broker3 através das chaves `peer`; pela regra do protocolo
(o de IP menor abre a sessão), o broker1 liga-se ao broker2 e o broker2 ao broker3.

| Nó | Configuração | Liga-se a | O que faz |
| --- | --- | --- | --- |
| broker1 (10.0.3.20) | `broker1.conf` | — | `peer` = broker2 |
| broker2 (10.0.4.20) | `broker2.conf` | — | `peer` = broker1 e broker3 |
| broker3 (10.0.5.20) | `broker3.conf` | — | `peer` = broker2 |
| pub1 | `publisher1.conf` | broker1 | `north/station7/temperature`, G1, 400 a 20/s |
| pub2 | `publisher2.conf` | broker1 | `north/station7/humidity`, G2, 400 a 20/s |
| pub3 | `publisher3.conf` | broker3 | `south/station1/particles`, G2, 200 a 10/s |
| sub1 | `subscriber1.conf` | broker3 | `north/*` G2 — a dois brokers de distância |
| sub2 | `subscriber2.conf` | broker3 | `east/*`; `at = 12` subscreve a humidade, `at = 18` cancela |
| sub3 | `subscriber3.conf` | broker2 | temperatura G1 — subscriber no broker do meio |
| sub4 | `subscriber4.conf` | broker1 | `south/*` G2 — sentido inverso, recebe do broker3 |

Ordem: capturas, os três brokers, os subscribers e por fim os publishers. Os
brokers podem arrancar por qualquer ordem: quem abre a sessão volta a tentar a cada
100 ms até o vizinho responder.

### Resultado esperado

| Subscriber | Publicações únicas | Duplicados no log |
| --- | --- | --- |
| sub1 | 800 (temperatura e humidade, vindas do broker1) | só de temperatura (G1) |
| sub2 | só humidade publicada entre ~12 e ~18 s do seu arranque (≈ 120) | nenhum |
| sub3 | 400 (temperatura) | permitidos (G1) |
| sub4 | 200 (partículas, vindas do broker3) | nenhum (G2) |

Para cada um, comparar com os logs dos publishers como na secção 6.

### Ensaios

1. **Baseline** e **10 % de perda** nas ligações L2 e L3 (entre os brokers).
2. **Subscrição tardia:** verificar que o sub2 só recebe humidade na janela das ações
   `at`, embora o publisher esteja no broker1, a dois brokers de distância.
3. **Falha do broker do meio:** SIGSTOP ao broker2 durante 2 s (recupera tudo) e
   durante 8 s (as sessões com ele são fechadas por falta de ACKs e as publicações
   pendentes para ele perdem-se; ao retomar, o broker1 volta a ligar-se e as
   publicações seguintes voltam a chegar).

### Medir o custo de cada ligação (relatório, §8.2)

Capturar em cada broker e contar, por par de brokers, os datagramas e os pacotes de
controlo:

```sh
# no broker2: tudo o que passa nas suas duas ligações entre brokers
tcpdump -i any -nn -w /tmp/tp2-b2.pcap 'host 10.0.3.20 or host 10.0.5.20'
# depois, por ligação e por plano
tcpdump -nn -r /tmp/tp2-b2.pcap 'udp and host 10.0.3.20' | wc -l   # dados broker1 ↔ broker2
tcpdump -nn -r /tmp/tp2-b2.pcap 'tcp and host 10.0.3.20' | wc -l   # controlo broker1 ↔ broker2
tcpdump -nn -r /tmp/tp2-b2.pcap 'udp and host 10.0.5.20' | wc -l   # dados broker2 ↔ broker3
```

**Mínimo necessário:** uma publicação só tem de atravessar uma ligação se do outro
lado houver um subscriber interessado. Neste cenário, sem perdas: broker1 → broker2
leva 800 PUBLISH (temperatura para o sub3 e para o sub1, humidade para o sub1 e o
sub2); broker2 → broker3 leva 800; broker3 → broker2 → broker1 leva 200 (partículas
para o sub4); cada PUBLISH tem o seu ACK. O controlo é um SUBSCRIBE e um OK por filtro
e por ligação, mais um UNSUBSCRIBE e um OK quando o sub2 cancela. Com perdas, a
diferença para o mínimo são as retransmissões.

Este cenário foi corrido em localhost com estas configurações (endereços e portas
trocados, mantendo a mesma ordem entre brokers) e 10 % de perda em todos os
processos: todos os subscribers receberam exatamente o esperado, sem duplicados em
G2. Não substitui o ensaio no CORE.

