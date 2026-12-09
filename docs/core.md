# Ensaios no CORE, fase a fase

Guia para construir a topologia do enunciado (§5.1) no CORE da VM, correr os
ensaios das quatro fases e guardar os registos e as capturas para o relatório.

| Fase | Configurações | Nós que correm a aplicação | Ensaios (secção) |
| --- | --- | --- | --- |
| 1 | `configs/core/fase1/` | broker1, pub1, sub1 | uma publicação G1 e uma G2, de ponta a ponta (§5) |
| 2 | `configs/core/fase2/` | broker1, pub1, sub1 | G1 com perdas, SIGSTOP curto e longo, subscriber parado sem dados (§6) |
| 3 | `configs/core/fase3/` | broker1, pub1–3, sub1–6 | G2, fan-out, seletividade, filtros sobrepostos, `at`, SIGSTOP (§7) |
| 4 | `configs/core/fase4/` | broker1–3, pub1–3, sub1–4 | três brokers, subscrição tardia, perdas, falha do broker do meio, custo por ligação (§8) |

Em todas as fases o ficheiro de configuração tem o nome do `--id` do processo
(`pub1.conf` → `--id pub1`), e cada log é `/tmp/tp2-f<fase>-<id>.log`.

## 1. Construir a topologia

Criar 4 nós router (r1–r4), 5 switches (sw1–sw5), 3 PC publishers,
6 PC subscribers e 3 PC brokers. Usar os serviços por omissão dos routers,
incluindo OSPF. Manter sempre a topologia inteira, mesmo nas fases com um broker.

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

Confirmar os gateways dos PC (a interface .1 do router da sua LAN); não substituir
o OSPF por rotas estáticas. Guardar a sessão. Depois de a arrancar, esperar que o
OSPF convirja e confirmar nas consolas:

```sh
# em pub1 e em sub1
ping -c 3 10.0.3.20 && ping -c 3 10.0.4.20 && ping -c 3 10.0.5.20
traceroute 10.0.3.20          # deve passar por L1
# em broker1
ping -c 3 10.0.4.20 && ping -c 3 10.0.5.20
```

## 2. Preparar (uma vez por sessão)

1. Copiar o projeto para a VM e, em **cada** consola de nó que for usar, definir o
   caminho absoluto:

   ```sh
   PROJECT=/caminho/absoluto/do/projeto
   ```

2. Confirmar que corre: `chmod +x "$PROJECT/run.sh"` e `python3 --version`
   (3.8 ou mais recente; só usa a biblioteca padrão).
3. Confirmar que `/tmp` é partilhado entre nós (no CORE normalmente é):
   `touch /tmp/tp2-teste` num nó e `ls /tmp/tp2-teste` noutro. Se não for, no fim
   de cada ensaio copiar os logs de cada nó para uma diretoria comum e usar
   `TP2_LOGS=/essa/diretoria` nas funções abaixo.
4. Antes de **cada** ensaio, apagar os logs dessa fase (os processos reescrevem os
   seus, mas um log antigo de outro processo baralha a verificação):

   ```sh
   rm -f /tmp/tp2-f3-*.log       # trocar 3 pela fase
   ```

5. Na consola onde vai verificar resultados, colar estas duas funções:

   ```sh
   verifica() {   # uso: verifica <fase> <subscriber> '<regex dos tópicos que ele pediu>'
     d=${TP2_LOGS:-/tmp}; log="$d/tp2-f$1-$2.log"
     cat "$d"/tp2-f"$1"-pub*.log | awk '{print $3, $4}' | grep -E "$3" | LC_ALL=C sort -u > "$d/tp2-esperado.txt"
     awk '{print $3, $4}' "$log" | LC_ALL=C sort -u > "$d/tp2-recebido.txt"
     total=$(wc -l < "$log"); unicas=$(wc -l < "$d/tp2-recebido.txt")
     echo "$2: pedidas $(wc -l < "$d/tp2-esperado.txt") | recebidas $unicas" \
          "| em falta $(LC_ALL=C comm -23 "$d/tp2-esperado.txt" "$d/tp2-recebido.txt" | wc -l)" \
          "| não pedidas $(LC_ALL=C comm -13 "$d/tp2-esperado.txt" "$d/tp2-recebido.txt" | wc -l)" \
          "| linhas repetidas $((total - unicas))"
   }
   custo() {      # uso: custo <captura.pcap> <IP origem> <IP destino>
     n() { tcpdump -nn -r "$1" "$2" 2>/dev/null | wc -l; }
     echo "$2 → $3:" \
          "PUBLISH $(n "$1" "src host $2 and dst host $3 and udp and udp[8] & 0xf0 = 0x80")" \
          "| ACK $(n "$1" "src host $2 and dst host $3 and udp and udp[8] & 0xf0 = 0xa0")" \
          "| TCP $(n "$1" "src host $2 and dst host $3 and tcp")"
   }
   ```

   `verifica` compara o log de um subscriber com os logs de todos os publishers da
   fase, só nos tópicos que ele pediu (o regex): **em falta** e **não pedidas**
   têm de ser 0 (exceto nos casos indicados); **linhas repetidas** são os
   duplicados no log (permitidos em G1, sempre 0 em G2). Depois de a correr, a
   lista das publicações em falta obtém-se com
   `LC_ALL=C comm -23 /tmp/tp2-esperado.txt /tmp/tp2-recebido.txt`.
   Para ver de que tópicos são as linhas repetidas:

   ```sh
   awk '{print $3, $4}' /tmp/tp2-f3-sub1.log | sort | uniq -d | awk '{print $1}' | sort | uniq -c
   ```

   `custo` conta, numa captura, os PUBLISH, os ACK e os pacotes TCP de um IP para
   outro, lendo o tipo no 1.º byte do datagrama (`udp[8]`, logo a seguir aos 8
   bytes do cabeçalho UDP).

## 3. Como correr um ensaio

Cada processo corre na consola do **seu** nó, sempre com este padrão:

```sh
"$PROJECT/run.sh" <broker|publisher|subscriber> --id <id> --config "$PROJECT/configs/core/fase<N>/<id>.conf"
# exemplos
"$PROJECT/run.sh" broker     --id broker1 --config "$PROJECT/configs/core/fase3/broker1.conf"
"$PROJECT/run.sh" subscriber --id sub2    --config "$PROJECT/configs/core/fase3/sub2.conf"
"$PROJECT/run.sh" publisher  --id pub3    --config "$PROJECT/configs/core/fase3/pub3.conf"
```

**Ordem:** (1) capturas, (2) brokers, (3) subscribers, (4) publishers, tudo em
**menos de ~10 s**. Os publishers esperam 5 s depois da sessão (`start_after`) e
publicam durante 30 s, e as ações `at` (18 s e 26 s, contadas do arranque de cada
subscriber) caem dentro desse período mesmo com essa folga. Todos os processos
terminam sozinhos (`duration`, ou `drain` nos publishers) e não escrevem nada no
terminal: não usar Ctrl+C. Esperar que todos terminem antes de verificar.

**Suspender um processo (SIGSTOP)**, como o banco de testes faz, ao grupo de
processos inteiro. Na consola do nó, em bash:

```sh
set -m                                    # cada comando em segundo plano fica no seu grupo
"$PROJECT/run.sh" subscriber --id sub6 --config "$PROJECT/configs/core/fase3/sub6.conf" &
pid=$!
# ... quando já houver entregas (tail -n 2 /tmp/tp2-f3-sub6.log):
date +%s%3N; kill -STOP -- "-$pid"; sleep 3; kill -CONT -- "-$pid"; date +%s%3N
wait "$pid"
```

Os `date` escrevem as horas da paragem e do regresso em milissegundos Unix, o
mesmo relógio da 1.ª coluna dos logs, para comparar com eles e com a captura.

**Perdas.** No CORE, abrir a configuração da ligação indicada (duplo clique na
ligação) e pôr 10 % de perda nas duas direções; confirmar com `ping -c 20` que há
perdas. Alternativa, se a VM permitir `tc`: nas consolas dos dois routers da
ligação, identificar a interface com `ip -br address` e aplicar nas **duas**
pontas:

```sh
tc qdisc replace dev <interface> root netem loss 10%
tc qdisc del dev <interface> root         # no fim, para repor
```

Não combinar as duas formas. No fim, repor a ligação (ou reabrir a sessão CORE
guardada) e voltar a confirmar a conectividade.

## 4. Capturas

Arrancar a captura **antes** das aplicações, numa consola extra do nó indicado em
cada fase, e pará-la com Ctrl+C depois de todos os processos terminarem:

```sh
tcpdump -i any -nn -s 0 -U -w /tmp/tp2-f3-base.pcap 'tcp port 7310 or udp port 7311'
```

Abrir no Wireshark. O 1.º byte de cada mensagem diz o tipo e a garantia
(ver [protocol.md](protocol.md)):

| 1.º byte | Mensagem | Filtro de visualização |
| --- | --- | --- |
| `10` `20` | HELLO, WELCOME | `tcp.port == 7310` |
| `34` `38` `40` `50` `60` `70` | SUBSCRIBE G1/G2, UNSUBSCRIBE, OK, ERROR, BYE | `tcp.port == 7310` |
| `84` `88` | PUBLISH G1 / G2 | `udp && (data.data[0] == 84 \|\| data.data[0] == 88)` |
| `94` `98` | DELIVER G1 / G2 | `udp && (data.data[0] == 94 \|\| data.data[0] == 98)` |
| `a0` | ACK (9 bytes) | `udp && data.data[0] == a0` |

Juntar `&& ip.addr == 10.0.2.32` para ver só um nó. Numa mensagem TCP, o tipo só
aparece em `data.data[0]` se ela começar no início do segmento; usar
*Follow TCP Stream* para ver a sequência completa. Para contar na consola, usar o
mesmo 1.º byte com tcpdump, como na função `custo`:

```sh
tcpdump -nn -r /tmp/tp2-f3-base.pcap 'dst host 10.0.2.32 and udp[8] & 0xf0 = 0x90' | wc -l   # DELIVER para sub2
```

## 5. Fase 1 — uma publicação de ponta a ponta

Nós: broker1, sub1, pub1. Captura no **broker1**. O pub1 publica uma temperatura
(G1) e uma humidade (G2); o sub1 subscreve `north/station7/*` em G2.

```sh
verifica 1 sub1 '^north/'      # esperado: pedidas 2 | recebidas 2 | em falta 0 | não pedidas 0 | repetidas 0
cat /tmp/tp2-f1-pub1.log /tmp/tp2-f1-sub1.log
```

Na captura deve ver-se, por esta ordem para cada cliente: ligação TCP, HELLO
(`10`), WELCOME (`20`), e só depois o primeiro datagrama. Depois: SUBSCRIBE G2
(`38`) e OK (`50`); para a temperatura, PUBLISH G1 (`84`) → ACK (`a0`) →
DELIVER G1 (`94`) → ACK; para a humidade, PUBLISH G2 (`88`) → ACK → DELIVER G2
(`98`) → ACK (as duas publicações partem ao mesmo tempo e podem aparecer
intercaladas); no fim, BYE (`70`) de cada cliente e OK. Esta
captura dá os valores reais de todos os campos para o **diagrama de sequência
(dry run)** do relatório: mostrar que o `message_id` e o tópico são iguais no
PUBLISH e no DELIVER, e que o `transmission_id` e o `session_id` mudam no broker.

## 6. Fase 2 — G1 com perdas e expulsão

Nós: broker1, sub1, pub1. Captura no **broker1**, um ficheiro por ensaio. O pub1
publica 800 temperaturas G1 em 40 s; o sub1 pede-as em G1.

```sh
verifica 2 sub1 '^north/station7/temperature '
```

| Ensaio | Como | Resultado esperado |
| --- | --- | --- |
| 2.1 Base | sem perdas | pedidas 800, em falta 0, não pedidas 0, repetidas 0 |
| 2.2 Perdas | 10 % na **L1** | em falta 0; repetidas ≥ 0 (G1 não elimina duplicados; com 800 mensagens costuma haver) |
| 2.3 SIGSTOP curto | sub1 parado 2 s durante as publicações | em falta 0; o sub1 mantém a sessão |
| 2.4 SIGSTOP longo | sub1 parado 8 s durante as publicações | o broker fecha a sessão ~5 s depois do último ACK; ao retomar, o sub1 termina; nenhuma linha no log depois da hora da paragem |
| 2.5 Sem dados | arrancar broker1 e sub1, esperar 10 s, só depois o pub1 | o sub1 **não** é expulso (não havia nada por entregar): em falta 0 |

Na captura:
- **2.2:** um PUBLISH/DELIVER sem ACK é repetido ~250 ms depois com o mesmo
  `transmission_id`, e só esse (retransmissão seletiva); várias publicações
  seguem antes de chegarem os ACK (pipelining).
- **2.3:** os DELIVER para o sub1 repetem-se a cada ~250 ms enquanto está parado.
- **2.4:** FIN do broker1 para o sub1 cerca de 5 s depois do último ACK do sub1, e
  depois disso nenhum DELIVER para ele (`ip.addr == 10.0.2.31`). Confirmar no log:
  a 1.ª coluna de `tail -n 1 /tmp/tp2-f2-sub1.log` é anterior à hora da paragem
  escrita pelo `date`.

## 7. Fase 3 — vários publishers e subscribers, G2

Nós: broker1, pub1–3, sub1–6. Captura no **broker1**.

| Nó | IP | O que faz |
| --- | --- | --- |
| pub1 | 10.0.1.10 | `north/station7/temperature`, G1, 600 a 20/s |
| pub2 | 10.0.1.11 | `north/station7/humidity`, G2, 600 a 20/s |
| pub3 | 10.0.1.12 | `south/station1/particles`, G2, 300 a 10/s |
| sub1 | 10.0.2.31 | `north/*` G2 |
| sub2 | 10.0.2.32 | `north/*` G2 **e** `north/station7/*` G1 (filtros sobrepostos) |
| sub3 | 10.0.2.33 | `north/station7/temperature` G2, num fluxo G1 |
| sub4 | 10.0.2.34 | `south/*` G1, num fluxo G2 |
| sub5 | 10.0.2.35 | `east/*` G2 (nada); aos 18 s subscreve `south/*`, aos 26 s cancela |
| sub6 | 10.0.2.36 | humidade e partículas, G2 (ensaios SIGSTOP) |

```sh
verifica 3 sub1 '^north/'
verifica 3 sub2 '^north/'
verifica 3 sub3 '^north/station7/temperature '
verifica 3 sub4 '^south/'
verifica 3 sub5 '^south/'
verifica 3 sub6 '^(north/station7/humidity|south/station1/particles) '
```

| Subscriber | Pedidas | Garantia efetiva | Linhas repetidas |
| --- | --- | --- | --- |
| sub1 | 1200 | temperatura G1, humidade G2 | só de temperatura |
| sub2 | 1200, **uma linha por chegada** apesar dos dois filtros | igual ao sub1 | só de temperatura |
| sub3 | 600 | G1 (o fluxo é G1) | permitidas |
| sub4 | 300 | G1 (a subscrição é G1) | permitidas |
| sub5 | só as partículas da janela 18–26 s (≈ 80): **em falta ≈ 220 é o esperado**, não pedidas 0 | G2 | 0 |
| sub6 | 900 | G2 | **0, sempre** |

| Ensaio | Como | Resultado esperado |
| --- | --- | --- |
| 3.1 Base | sem perdas | tabela acima, sem linhas repetidas |
| 3.2 Perdas | 10 % na **L1** | em falta 0; repetidas só nos tópicos com garantia efetiva G1 |
| 3.3 SIGSTOP curto | sub6 parado 3 s | sub6: em falta 0, repetidas 0; os outros não abrandam |
| 3.4 SIGSTOP longo | sub6 parado 8 s | sub6 expulso ao fim de 5 s; todos os outros completos |

Na captura:
- **Filtros sobrepostos:** o número de DELIVER para o sub2 (10.0.2.32) é igual ao
  do sub1 (10.0.2.31): uma cópia por publicação, decidida no broker.

  ```sh
  for ip in 10.0.2.31 10.0.2.32; do tcpdump -nn -r /tmp/tp2-f3-base.pcap "dst host $ip and udp[8] & 0xf0 = 0x90" | wc -l; done
  ```

- **Seletividade e cancelamento:** os DELIVER para o sub5 só existem entre o
  SUBSCRIBE e o UNSUBSCRIBE dele (~8 s); nenhum antes nem depois:

  ```sh
  tcpdump -nn -tttt -r /tmp/tp2-f3-base.pcap 'dst host 10.0.2.35 and udp[8] & 0xf0 = 0x90' | sed -n '1p;$p'
  ```

- **Garantia no cabeçalho:** DELIVER de temperatura com `94` (G1) e de humidade
  com `98` (G2), mesmo para o sub2 que tem um filtro G1.
- **Independência (3.3/3.4):** enquanto o sub6 está parado, os DELIVER para os
  outros continuam ao mesmo ritmo; o mesmo `message_id` vai para subscribers
  diferentes com `transmission_id` diferentes.

## 8. Fase 4 — três brokers em linha (flooding)

Nós: broker1–3, pub1–3, sub1–4. Os subscribers continuam todos na sw2, mas cada um
liga-se ao broker da sua configuração. O broker1 abre a sessão com o broker2 e o
broker2 com o broker3 (o de IP menor abre); os brokers podem arrancar por qualquer
ordem. Captura no **broker2** (vê as duas ligações entre brokers); opcionalmente
também no broker1 e no broker3.

| Nó | Liga-se a | O que faz |
| --- | --- | --- |
| broker1 | broker2 | `peer` = broker2 |
| broker2 | broker1, broker3 | `peer` = broker1 e broker3 |
| broker3 | broker2 | `peer` = broker2 |
| pub1 | broker1 | `north/station7/temperature` G1 600 a 20/s **e** `south/station3/temperature` G1 300 a 10/s |
| pub2 | broker1 | `north/station7/humidity` G2, 600 a 20/s |
| pub3 | broker3 | `south/station1/particles` G2, 300 a 10/s |
| sub1 | broker3 | `north/*` G2, a dois brokers dos publishers |
| sub2 | broker3 | `east/*`; aos 18 s subscreve a humidade, aos 26 s cancela |
| sub3 | broker2 | temperatura G1, no broker do meio |
| sub4 | broker1 | `south/*` G2: partículas vindas do broker3 e `south/station3` local |

```sh
verifica 4 sub1 '^north/'
verifica 4 sub2 '^north/station7/humidity '
verifica 4 sub3 '^north/station7/temperature '
verifica 4 sub4 '^south/'
```

| Subscriber | Pedidas | Linhas repetidas |
| --- | --- | --- |
| sub1 | 1200 | só de temperatura (G1) |
| sub2 | só a humidade da janela 18–26 s (≈ 160): **em falta ≈ 440 é o esperado**, não pedidas 0 | 0 |
| sub3 | 600 | permitidas (G1) |
| sub4 | 600 (300 partículas + 300 `south/station3/temperature`) | só de `south/station3/temperature` (fluxo G1) |

| Ensaio | Como | Resultado esperado |
| --- | --- | --- |
| 4.1 Base | sem perdas | tabela acima, sem linhas repetidas; custo por ligação como abaixo |
| 4.2 Perdas | 10 % na **L2** e na **L3** (as ligações entre brokers) | em falta 0; repetidas só em G1 |
| 4.3 Subscrição tardia | (no próprio 4.1) | o sub2, no broker3, recebe humidade publicada no broker1 só a partir do SUBSCRIBE dos 18 s |
| 4.4 Broker do meio parado 2 s | SIGSTOP ao broker2 (como em §3) | em falta 0 em todos |
| 4.5 Broker do meio parado 8 s | SIGSTOP ao broker2 | broker1 e broker3 fecham a sessão com ele ao fim de 5 s; perdem-se as publicações que atravessavam o broker2 nesse período (em falta > 0 no sub1, sub3 e sub4, todas dessa janela); ao retomar, o broker1 volta a ligar-se e as seguintes chegam |

**Custo por ligação (relatório, §8.2).** Com a captura do broker2 do ensaio 4.1:

```sh
custo /tmp/tp2-f4-base.pcap 10.0.3.20 10.0.4.20     # broker1 → broker2
custo /tmp/tp2-f4-base.pcap 10.0.4.20 10.0.3.20     # broker2 → broker1
custo /tmp/tp2-f4-base.pcap 10.0.4.20 10.0.5.20     # broker2 → broker3
custo /tmp/tp2-f4-base.pcap 10.0.5.20 10.0.4.20     # broker3 → broker2
```

| Sentido | PUBLISH com flooding | Mínimo necessário | ACK |
| --- | --- | --- | --- |
| broker1 → broker2 | 1500 | 1200 | 300 |
| broker2 → broker1 | 300 | 300 | 1500 |
| broker2 → broker3 | 1500 | 1200 | 300 |
| broker3 → broker2 | 300 | 300 | 1500 |

As 300 a mais em cada sentido "para a direita" são o `south/station3/temperature`,
que só o sub4 (no broker1) pede: com flooding atravessa a linha inteira na mesma.
É esse o custo do flooding; com propagação de subscrições não sairia do broker1,
mas cada subscrição passaria a viajar entre brokers. No TCP entre brokers só há a
sessão (ligação, HELLO, WELCOME e o fecho), porque as subscrições não saem do
broker onde foram feitas. Com perdas, os PUBLISH a mais são retransmissões.

## 9. O que guardar para o relatório

Por ensaio: a captura (`.pcap`), os logs de todos os processos dessa fase, a saída
de `verifica` (e de `custo` na Fase 4), as condições (que ligação, que perda) e as
horas de SIGSTOP/SIGCONT. Guardar também a sessão CORE e as versões da VM, do CORE
e do Python. Os logs de cada ensaio têm de ser copiados antes do seguinte, porque
são reescritos:

```sh
mkdir -p ~/tp2-resultados/f3-base && cp /tmp/tp2-f3-* ~/tp2-resultados/f3-base/
```

O enunciado (§8.2) pede, em particular, que as capturas mostrem:

| Pedido | Onde |
| --- | --- |
| sessão TCP antes do 1.º datagrama de cada cliente | qualquer captura (§5) |
| quantos datagramas seguem antes de o outro lado responder; o que é retransmitido depois de uma perda | ensaio 2.2 |
| nenhum datagrama para um subscriber que não pediu o tópico, ou que já o cancelou | sub5 na Fase 3 |
| datagramas recebidos por entrega com filtros sobrepostos | sub2 na Fase 3 |
| datagramas por publicação e pacotes de controlo em cada ligação entre brokers, comparados com o mínimo | `custo` na Fase 4 |
