# Protocolos SubControl e EventCast — formato binário

Cada protocolo tem **o seu cabeçalho fixo**: o **SubControl**, plano de controlo
sobre TCP (sessão, subscrições, fecho), e o **EventCast**, plano de dados sobre
UDP (publicações, entregas e as suas confirmações). Tudo é construído e lido campo
a campo em `src/protocol.py`, com `struct.pack`/`struct.unpack` da biblioteca padrão
(secção 1.1); não se usa nenhuma biblioteca de serialização.

## 1. Regras gerais

1. Os inteiros são **sem sinal e big endian** (ordem de rede).
2. Um **texto** (ID, filtro, motivo de erro) é **1 byte com o tamanho** seguido
   desses bytes em UTF-8, sem terminador. Máximo: 255 bytes.
   Exemplo: `"sub1"` → `04 73 75 62 31`.
3. Todos os **identificadores** (`transmission_id`, `session_id`, `message_id`)
   têm **4 bytes**. As **portas** têm 2 bytes.
4. **Tudo o que vai por TCP usa o cabeçalho SubControl; tudo o que vai por UDP
   usa o cabeçalho EventCast.** Cada cabeçalho fixo tem só campos que fazem sentido
   para **todas** as mensagens que o usam.

### 1.1 Empacotar e desempacotar (`struct`)

Os campos numéricos são convertidos em bytes com `struct.pack` e lidos com
`struct.unpack`, sempre com `!` (ordem de rede, big endian). Cada formato descreve,
campo a campo, o layout que nós definimos: `B` = 1 byte, `H` = 2 bytes, `I` = 4
bytes, todos sem sinal.

| Formato | Campos | Bytes |
| --- | --- | --- |
| `!BHI` | cabeçalho SubControl: 1.º byte · comprimento · transmission_id | 7 |
| `!BII` | cabeçalho EventCast: 1.º byte · transmission_id · session_id | 9 |
| `!IBH` | PUBLISH/DELIVER: message_id · tamanho do tópico · tamanho do payload | 7 |
| `!BH` | HELLO: role · porta UDP do cliente (segue-se o client_id) | 3 |
| `!IH` | WELCOME: session_id · porta UDP do broker (segue-se o broker_id) | 6 |
| `!B` | tamanho de um texto | 1 |

O 1.º byte (tipo, qos e reservado) é montado com operações de bits antes do
`pack`, porque o `struct` trabalha com bytes inteiros. Textos, o tópico e o payload
não passam pelo `struct`: são os próprios bytes, com o tamanho à frente ou no
cabeçalho. Um valor que não caiba no seu campo dá erro de protocolo, e a leitura
de um corpo (`Reader`) rejeita mensagens truncadas ou com bytes a mais.

```python
EVENT_HEADER = struct.Struct("!BII")
packet = EVENT_HEADER.pack(first, transmission_id, session_id) + body          # empacotar
first, transmission_id, session_id = EVENT_HEADER.unpack_from(data)             # desempacotar
```

Mensagem **SubControl** (HELLO, WELCOME, SUBSCRIBE, UNSUBSCRIBE, OK, ERROR, BYE):

```text
┌───────────────────────┬──────────────────────┐
│ cabeçalho SubControl  │ corpo                │
│ fixo (7 B)            │ (campos de controlo  │
│                       │ próprios do tipo)    │
└───────────────────────┴──────────────────────┘
```

Mensagem **EventCast** (PUBLISH, DELIVER, ACK):

```text
┌───────────────────────┬────────────────────────────────────┬─────────┐
│ cabeçalho EventCast   │ cabeçalho variável                 │ payload │
│ fixo (9 B)            │ (PUBLISH/DELIVER: message_id,      │ (opaco) │
│                       │ tamanhos e tópico)                 │         │
└───────────────────────┴────────────────────────────────────┴─────────┘
       o ACK é só o cabeçalho fixo (9 B): não tem nada a seguir
```

Toda a informação de controlo está no cabeçalho (fixo ou variável). O **payload**
é o único conteúdo opaco: o protocolo transporta-o sem o interpretar. Só existe
no PUBLISH e no DELIVER, as únicas mensagens que levam uma publicação.

## 2. Cabeçalhos

| Cabeçalho | Transporte | Mensagens | Tamanho |
| --- | --- | --- | --- |
| SubControl | TCP | HELLO, WELCOME, SUBSCRIBE, UNSUBSCRIBE, OK, ERROR, BYE | 7 bytes |
| EventCast | UDP | PUBLISH, DELIVER, ACK | 9 bytes |

### 2.1 Primeiro byte (igual nos dois)

```text
┌────────┬────────┬────────────┐
│ tipo   │ qos    │ reservado  │
│ 4 bits │ 2 bits │ 2 bits = 0 │
└────────┴────────┴────────────┘
  bits 7–4  3–2      1–0
```

| Campo | Tamanho | Significado |
| --- | --- | --- |
| tipo | 4 bits | que mensagem é (tabela abaixo) |
| qos | 2 bits | garantia: 1 = G1, 2 = G2; 0 nos tipos sem garantia |
| reservado | 2 bits | sempre 0; se não for, a mensagem é rejeitada |

| Tipo | Valor | Protocolo | qos no 1.º byte | 1.º byte |
| --- | --- | --- | --- | --- |
| HELLO | 1 | SubControl (TCP) | 0 | `10` |
| WELCOME | 2 | SubControl (TCP) | 0 | `20` |
| SUBSCRIBE | 3 | SubControl (TCP) | 1 ou 2 (da subscrição) | `34` / `38` |
| UNSUBSCRIBE | 4 | SubControl (TCP) | 0 | `40` |
| OK | 5 | SubControl (TCP) | 0 | `50` |
| ERROR | 6 | SubControl (TCP) | 0 | `60` |
| BYE | 7 | SubControl (TCP) | 0 | `70` |
| PUBLISH | 8 | EventCast (UDP) | 1 ou 2 (do fluxo) | `84` / `88` |
| DELIVER | 9 | EventCast (UDP) | 1 ou 2 (efetivo) | `94` / `98` |
| ACK | 10 | EventCast (UDP) | 0 | `a0` |

Os tipos são únicos nos dois protocolos: um tipo EventCast (8–10) a chegar por TCP,
ou um tipo SubControl (1–7) a chegar por UDP, é rejeitado.

**Leitura rápida do 1.º byte em hexadecimal:** o 1.º algarismo é o tipo; o 2.º é
`4` para G1, `8` para G2 e `0` sem qos (porque `01 00` = 4 e `10 00` = 8).
Os valores 0 e 11–15 do tipo estão livres (a Fase 4 não precisou de tipos novos).

No código:

```python
primeiro = (tipo << 4) | (qos << 2)                 # construir
tipo, qos = primeiro >> 4, (primeiro >> 2) & 0b11   # ler
```

### 2.2 Cabeçalho SubControl (TCP, 7 bytes)

```text
 byte 0                     bytes 1–2              bytes 3–6
┌──────┬─────┬────────────┐ ┌────────────────────┐ ┌──────────────────────┐
│ tipo │ qos │ reservado  │ │ comprimento corpo  │ │ transmission_id      │
│ 4 b  │ 2 b │ 2 b = 0    │ │ 16 bits            │ │ 32 bits              │
└──────┴─────┴────────────┘ └────────────────────┘ └──────────────────────┘
```

| Campo | Bytes | Tamanho | Significado |
| --- | --- | --- | --- |
| 1.º byte | 0 | 1 byte | tipo, qos e reservado (secção 2.1) |
| comprimento | 1–2 | 2 bytes | número de bytes do corpo; 0 no OK e no BYE |
| transmission_id | 3–6 | 4 bytes | liga cada resposta (WELCOME, OK, ERROR) ao pedido a que responde |

### 2.3 Cabeçalho EventCast (UDP, 9 bytes)

```text
 byte 0                     bytes 1–4                 bytes 5–8
┌──────┬─────┬────────────┐ ┌───────────────────────┐ ┌──────────────────┐
│ tipo │ qos │ reservado  │ │ transmission_id       │ │ session_id       │
│ 4 b  │ 2 b │ 2 b = 0    │ │ 32 bits               │ │ 32 bits          │
└──────┴─────┴────────────┘ └───────────────────────┘ └──────────────────┘
```

| Campo | Bytes | Tamanho | Significado |
| --- | --- | --- | --- |
| 1.º byte | 0 | 1 byte | tipo (8 = PUBLISH, 9 = DELIVER, 10 = ACK), qos e reservado (secção 2.1) |
| transmission_id | 1–4 | 4 bytes | número de sequência deste envio; o ACK repete-o para dizer o que confirma |
| session_id | 5–8 | 4 bytes | sessão do emissor (PUBLISH, ACK do subscriber) ou do destinatário (DELIVER, ACK do broker) nesse salto |

Não há campo `comprimento`: no UDP cada datagrama já é uma mensagem inteira.

### Porque estes campos e tamanhos

- **Dois cabeçalhos:** TCP e UDP precisam de coisas diferentes, e num cabeçalho
  fixo cada campo tem de fazer sentido para todas as mensagens que o usam.
  - O **comprimento** só é preciso no TCP: o TCP é um fluxo de bytes e é o
    comprimento que diz onde acaba cada mensagem. No UDP o datagrama já tem
    fronteiras.
  - O **session_id** só é preciso no UDP: todos os datagramas (incluindo o ACK)
    o usam para o broker validar a origem. No TCP, a própria ligação já
    identifica a sessão.
  - Os **tamanhos do tópico e do payload** só fazem sentido nas mensagens que
    têm tópico e payload (PUBLISH e DELIVER), por isso não estão no cabeçalho fixo
    EventCast: estão no cabeçalho variável dessas duas mensagens (secção 3). Assim
    o ACK não leva campos sempre a zero.
- **O ACK usa o cabeçalho EventCast:** viaja por UDP e faz parte da fiabilidade do
  plano de dados. O cabeçalho tem exatamente o que o ACK precisa (o
  `transmission_id` que confirma e o `session_id`), por isso o ACK tem 9 bytes e
  nenhum campo vazio.
- **tipo, 4 bits:** há 10 tipos e 4 bits dão 16 valores.
- **qos, 2 bits:** só existem os valores 1 e 2. É um indicador de estado, por
  isso vai no cabeçalho; é assim que o recetor sabe a garantia de cada entrega.
- **comprimento (SubControl), 16 bits:** o maior corpo de controlo leva um texto
  de até 255 bytes e mais alguns campos (máximo 262 bytes), por isso 1 byte não
  chega e 2 bytes chegam com folga.
- **IDs, 32 bits:** a 20 msg/s, 2³² valores duram 6,8 anos. Os contadores começam
  em 1 e nunca dão a volta: se um se esgotasse, a sessão terminava em vez de
  reutilizar um valor que ainda pudesse estar à espera de ACK.
- **Sem campo de versão:** os três papéis são entregues e lançados a partir do
  mesmo arquivo, por isso nunca convivem versões diferentes do protocolo.
- **Sem "magic":** no UDP, um datagrama só é aceite se o `session_id`, o papel e
  o IP/porta de origem corresponderem a uma sessão; no TCP, o comprimento delimita
  as mensagens. Um tipo inválido, bits reservados ≠ 0 ou um qos impossível
  continuam a denunciar dados que não são do protocolo.

## 3. Conteúdo de cada mensagem

### Mensagens SubControl (TCP)

Cabeçalho SubControl (7 B) seguido do corpo:

| Mensagem | Corpo (pela ordem de transmissão) |
| --- | --- |
| HELLO | role (1) · porta UDP do cliente (2) · client_id (texto) |
| WELCOME | session_id (4) · porta UDP do broker (2) · broker_id (texto) |
| SUBSCRIBE | filtro (texto) — o qos da subscrição está no 1.º byte |
| UNSUBSCRIBE | filtro (texto) |
| OK | vazio |
| ERROR | motivo (texto) |
| BYE | vazio |

Roles: publisher = 1, subscriber = 2, broker = 3 (um broker vizinho, secção 9).

### Mensagens EventCast (UDP)

Cabeçalho EventCast (9 B) seguido de:

| Mensagem | Cabeçalho variável | Payload |
| --- | --- | --- |
| PUBLISH | message_id (4) · tamanho do tópico (1) · tamanho do payload (2) · tópico (UTF-8) | `reading N of C` |
| DELIVER | igual ao PUBLISH | igual |
| ACK | — (só o cabeçalho fixo) | — |

O tópico faz parte do cabeçalho variável porque é controlo: o broker lê-o para
decidir a quem entrega. Vem depois dos dois tamanhos, sem prefixo próprio, porque o
seu tamanho já está no campo tamanho do tópico.

| Campo (PUBLISH/DELIVER) | Tamanho | Significado |
| --- | --- | --- |
| message_id | 4 bytes | identificador da publicação, de ponta a ponta |
| tamanho do tópico | 1 byte | número de bytes do tópico (máximo 255) |
| tamanho do payload | 2 bytes | número de bytes do payload |
| tópico | variável | `regiao/estacao/metrica` em UTF-8 |
| payload | variável | conteúdo opaco (`reading N of C`) |

O datagrama de um PUBLISH ou DELIVER tem de ter exatamente
`9 + 7 + tamanho do tópico + tamanho do payload` bytes; um ACK tem exatamente 9.

### O payload

O payload vem depois do tópico, e o seu tamanho está no campo tamanho do payload.
O publisher gera um conteúdo sintético e legível, em UTF-8:
`reading N of C`, em que **N** é o número da leitura **dentro daquele fluxo**
(1, 2, …) e **C** é o total de leituras do fluxo (o `count` da configuração).
Lê-se diretamente numa captura: "leitura 1 de 100". Exemplo, 16 bytes:
`reading 1 of 100` → `72 65 61 64 69 6e 67 20 31 20 6f 66 20 31 30 30`.

O N não é o `message_id`: é só conteúdo. Com dois fluxos, a 1.ª temperatura e a
1.ª humidade têm ambas `reading 1 of …`, mas `message_id` diferentes.

O payload é opaco: o broker copia-o do PUBLISH para o DELIVER sem o ler, e nada
no protocolo (encaminhamento, ACK, retransmissão, deduplicação) depende do seu
conteúdo; só o tamanho é usado, para validar o datagrama. A publicação é
identificada pelo par tópico + `message_id`, que estão no cabeçalho variável.

## 4. Sequência completa, byte a byte

Valores reais gerados por `protocol.py` (os `session_id` reais são aleatórios;
aqui usam-se `0x11` para o publisher e `0x22` para o subscriber).

```text
 sub1                         broker1                          pub1
  |-(1) HELLO tx=1 ------------>|                                |
  |<-(2) WELCOME tx=1 ----------|                                |
  |-(3) SUBSCRIBE tx=2 G2 ----->|                                |
  |<-(4) OK tx=2 ---------------|                                |
  |                             |<------------ (5) HELLO tx=1 ---|
  |                             |--- (6) WELCOME tx=1 ---------->|
  |                             |        ... start_after ...     |
  |                             |<---------- (7) PUBLISH tx=1 ---|  UDP
  |                             |--- (8) ACK tx=1 -------------->|  UDP
  |<-(9) DELIVER tx=1 ----------|                                |  UDP
  |-(10) ACK tx=1 ------------->|                                |  UDP
  |-(11) UNSUBSCRIBE tx=3 ----->|                                |
  |<-(12) OK tx=3 --------------|                                |
  |                             |<-------------- (13) BYE tx=2 --|
  |                             |--- (14) OK tx=2 -------------->|
```

### (1) HELLO — cliente → broker, TCP, 15 bytes

```text
10                  tipo 1 (HELLO), qos 0
00 08               corpo = 8 bytes
00 00 00 01         transmission_id = 1
02                  role = 2 (subscriber)
9c 41               porta UDP do cliente = 40001
04 73 75 62 31      client_id = "sub1"
```

Abre a sessão: diz quem é o cliente e em que porta UDP vai receber.

### (2) WELCOME — broker → cliente, TCP, 21 bytes

```text
20                  tipo 2 (WELCOME)
00 0e               corpo = 14 bytes
00 00 00 01         transmission_id = 1 (responde ao HELLO tx=1)
00 00 00 22         session_id (aleatório, escolhido pelo broker)
1c 8f               porta UDP do broker = 7311
07 62 72 6f 6b 65 72 31   broker_id = "broker1"
```

É assim que o cliente descobre a porta UDP do broker (só conhece `broker_control`)
e o `session_id` que vai pôr em todos os seus datagramas.

### (3) SUBSCRIBE — subscriber → broker, TCP, 15 bytes

```text
38                  tipo 3 (SUBSCRIBE), qos 2 → 0011 10 00
00 08               corpo = 8 bytes
00 00 00 02         transmission_id = 2
07 6e 6f 72 74 68 2f 2a   filtro = "north/*"
```

Um por cada linha `subscribe` e por cada `at … subscribe=`.

### (4) OK — broker → cliente, TCP, 7 bytes

```text
50  00 00  00 00 00 02     tipo 5 (OK), corpo vazio, confirma o pedido tx=2
```

### (7) PUBLISH — publisher → broker, UDP, 55 bytes

```text
88                  tipo 8 (PUBLISH), qos 2 → 1000 10 00      ┐
00 00 00 01         transmission_id = 1                       │ cabeçalho EventCast (9 B)
00 00 00 11         session_id do publisher                   ┘
00 00 00 01         message_id = 1                            ┐
17                  tamanho do tópico = 23 bytes              │ cabeçalho variável
00 10               tamanho do payload = 16 bytes             │ (7 B + tópico = 30 B)
6e 6f … 79          tópico = "north/station7/humidity" (23 B) ┘
72 65 61 64 69 6e 67 20 31 20 6f 66 20 31 30 30   PAYLOAD = "reading 1 of 100"
```

Total: 9 (cabeçalho fixo) + 30 (cabeçalho variável) + 16 (payload) = 55 bytes.

### (8) ACK — broker → publisher, UDP, 9 bytes

```text
a0  00 00 00 01  00 00 00 11     tipo 10 (ACK), confirma o tx=1, sessão do publisher
```

Significa "o broker aceitou a publicação" e passou a ser responsável por a entregar.
Não significa que os subscribers já a receberam.

### (9) DELIVER — broker → subscriber, UDP, 55 bytes

```text
98                  tipo 9 (DELIVER), qos 2 (efetivo)
00 00 00 01         transmission_id = 1 ← contador do broker PARA ESTE subscriber
00 00 00 22         session_id ← agora é o do SUBSCRIBER
00 00 00 01         message_id = 1 ← igual ao do publisher
17                  tamanho do tópico = 23 ← igual
00 10               tamanho do payload = 16 ← igual
6e 6f … 79          tópico ← igual
72 65 61 64 69 6e 67 20 31 20 6f 66 20 31 30 30   payload ← igual (copiado sem ser lido)
```

### (10) ACK — subscriber → broker, UDP, 9 bytes

```text
a0  00 00 00 01  00 00 00 22     tipo 10 (ACK), confirma o tx=1, sessão do subscriber
```

### (11) UNSUBSCRIBE, ERROR e BYE

```text
40  00 08  00 00 00 03  07 6e 6f 72 74 68 2f 2a        UNSUBSCRIBE "north/*", tx=3
60  00 0e  00 00 00 03  0d 69 6e … 63                  ERROR "invalid topic" ao pedido tx=3
70  00 00  00 00 00 02                                 BYE, corpo vazio, tx=2
```

## 5. Identificadores

| ID | Quem escolhe | Âmbito | Onde vai |
| --- | --- | --- | --- |
| `transmission_id` | cada emissor, contador próprio a partir de 1 | um salto | cabeçalho fixo (SubControl e EventCast) |
| `session_id` | o broker, aleatório, no WELCOME | uma sessão cliente ↔ broker | corpo do WELCOME; cabeçalho EventCast |
| `message_id` | o publisher, contador a partir de 1 | de ponta a ponta | cabeçalho variável do PUBLISH/DELIVER e logs |

Contadores de `transmission_id`: os pedidos TCP de cada cliente (HELLO = 1,
SUBSCRIBE = 2, …); os PUBLISH do publisher; os DELIVER do broker, **um contador
por subscriber**. Respostas (WELCOME, OK, ERROR) e ACKs não têm contador:
repetem o `transmission_id` do que respondem ou confirmam.

O broker troca o `session_id` e o `transmission_id` ao encaminhar (ambos no
cabeçalho EventCast); o `message_id`, o tópico, o payload e os dois tamanhos
chegam ao subscriber inalterados. O par tópico + `message_id` identifica uma
publicação, porque dois publishers nunca partilham um tópico.

## 6. Validação e mensagens truncadas

Uma mensagem é rejeitada se: o tipo não existir (0 ou 11–15) ou não pertencer ao
protocolo por onde chegou, os bits reservados não forem 0, o qos não for válido para
o tipo (1/2 em SUBSCRIBE, PUBLISH, DELIVER; 0 nos outros), um campo terminar antes
do fim, sobrarem bytes, um texto não for UTF-8 válido, ou um tópico/filtro não
cumprir as regras do enunciado.

- **UDP:** cada datagrama é exatamente uma mensagem EventCast. Com menos de 9 bytes
  é descartado. Um ACK tem de ter exatamente 9 bytes; um PUBLISH ou DELIVER tem de
  ter exatamente `9 + 7 + tamanho do tópico + tamanho do payload`. Um datagrama
  que não cumpra isto é descartado sem afetar outras sessões.
- **TCP:** o TCP pode partir ou juntar mensagens. Se ainda não chegaram os 7 bytes
  do cabeçalho ou o corpo todo, `pop_control_frame` **espera por mais bytes** (uma
  leitura parcial é normal num stream). Um cabeçalho inválido (incluindo um tipo
  EventCast, que só circula em UDP) fecha essa ligação; um corpo inválido num
  pedido completo recebe ERROR.

Um datagrama só é aceite pelo broker se o `session_id` do cabeçalho corresponder a
uma sessão ativa com o papel certo e o IP/porta de origem registados no
HELLO/WELCOME. O cliente só aceita datagramas vindos do IP/porta do broker
aprendidos no WELCOME e com o seu `session_id`. Não é autenticação criptográfica.

## 7. Sessão

O cliente liga-se por TCP a `broker_control`, abre um socket UDP numa porta efémera
e anuncia-a no HELLO. O broker atribui um `session_id` aleatório de 32 bits, não
nulo e diferente das sessões ativas, e só aceita UDP do cliente depois de ter
escrito o WELCOME completo no TCP. O cliente só envia UDP depois de receber e
validar o WELCOME.

## 8. Fiabilidade e temporizadores

| Mecanismo | Valor / origem | Efeito |
| --- | --- | --- |
| Retransmissão UDP | 250 ms | Reenvia só as transmissões sem ACK, com os mesmos bytes e IDs |
| Ciclo de eventos do cliente | espera máxima 20 ms | Trata controlo, dados e geração |
| Ciclo do broker | espera máxima 50 ms | Trata sessões, retransmissões e expulsão |
| Tentativas de ligação TCP | 100 ms | Permite arrancar os papéis ao mesmo tempo |
| Limite para estabelecer sessão | 10 s | Termina com erro se o broker não responder |
| Limite de resposta SubControl | 10 s | Termina com erro perante pedido sem resposta |
| `start_after` | configuração | Conta desde o WELCOME |
| `duration` | configuração | Limita broker e subscriber (desde o arranque do processo) |
| `drain` | configuração | Máximo após a última publicação; termina antes se tudo confirmado |
| `evict_after` | configuração | Tempo sem ACKs, havendo pendentes, até o broker expulsar o subscriber |

**Retransmissão seletiva com várias mensagens em trânsito.** Não se espera pelo ACK
de uma publicação para enviar a seguinte. Cada transmissão pendente tem o seu
temporizador; passados 250 ms sem ACK é reenviada com os mesmos bytes. Um ACK
confirma uma só transmissão (não é cumulativo). Não há janela máxima nem controlo
de congestionamento.

**Expulsão.** O primeiro pendente de um subscriber inicia a contagem. Cada ACK que
remove um pendente reinicia-a (se ainda houver pendentes). Sem pendentes não há
expulsão. Ao atingir `evict_after`, o broker fecha o TCP e descarta sessão,
filtros e pendentes.

**G1 e G2.** Em G1, cada PUBLISH recebido pelo broker gera entregas e cada DELIVER
que chega ao subscriber dá uma linha no log, mesmo repetido. Em G2, o broker guarda
os pares tópico + `message_id` já recebidos de cada publisher (não volta a gerar
entregas) e o subscriber guarda os que já escreveu (não escreve de novo, mas
confirma, para o broker parar de retransmitir). Uma publicação que corresponda a
vários filtros do mesmo subscriber é entregue uma vez, com
`qos = min(qos do fluxo, maior qos dos filtros)`. O subscriber faz `flush` do log
antes de enviar o ACK.

## 9. Vários brokers (Fase 4)

Os brokers ligam-se aos vizinhos dados pelas chaves `peer`, e só a esses. Entre
brokers correm **os mesmos dois protocolos, com as mesmas mensagens**: não há tipos
novos nem alterações ao cabeçalho. O que muda é o papel da sessão (role = 3).

```text
pub ──► broker1 ═════► broker2 ═════► broker3 ──► sub
          (b1 inicia)     (b2 inicia)
```

### 9.1 Sessão entre vizinhos

- **Quem inicia:** dos dois vizinhos, o de `(IP, porta de controlo)` menor. O outro
  espera. Cada broker decide sozinho com a sua configuração, e nunca há duas
  sessões entre os mesmos dois brokers. No CORE: broker1 → broker2 e broker2 → broker3.
- O que inicia liga-se por TCP ao `peer` (a partir do seu `bind`) **como um cliente**
  e envia **HELLO** com role = 3, a sua porta de dados e o seu `--id`. O outro
  responde **WELCOME** com o `session_id` e a sua porta de dados. Assim cada um
  fica a saber a porta UDP do outro.
- Um HELLO com role = 3 só é aceite se vier do IP de um `peer` configurado.
- A sessão serve os dois sentidos: os datagramas EventCast entre os dois levam esse
  `session_id`, e só são aceites vindos do IP/porta de dados do vizinho.
- Se a ligação falhar ou cair, o broker que inicia volta a tentar a cada 100 ms,
  até ao fim de `duration`.

### 9.2 O que os brokers trocam

| Mensagem | Numa sessão entre brokers quer dizer |
| --- | --- |
| HELLO (role 3) / WELCOME | abrir a sessão e trocar portas de dados |
| PUBLISH | uma publicação reencaminhada para o vizinho |
| ACK | confirma esse PUBLISH (salto a salto) |

As subscrições **não saem do broker onde foram feitas**: um broker não envia
SUBSCRIBE/UNSUBSCRIBE aos vizinhos e recusa-os (ERROR) se um vizinho os enviar.

### 9.3 Encaminhamento: flooding com *split horizon*

Cada publicação que um broker aceita (de um publisher ou de um vizinho) é:

1. entregue aos **seus** subscribers com um filtro que corresponda ao tópico
   (DELIVER, exatamente como nas Fases 1–3);
2. enviada como **PUBLISH a todos os vizinhos, exceto àquele de onde veio**
   (*split horizon*).

Sem a exceção do passo 2, broker1 e broker2 devolviam um ao outro cada publicação,
indefinidamente. Como os brokers estão ligados **em linha** (sem ciclos), o
*split horizon* chega para cada publicação atravessar cada ligação **uma única vez**.

Exemplo: um publisher do broker1 publica `north/station7/temperature`.

```text
pub ─PUBLISH─► broker1 ─PUBLISH─► broker2 ─PUBLISH─► broker3 ─DELIVER─► sub (north/*)
pub ◄── ACK ── broker1 ◄── ACK ── broker2 ◄── ACK ── broker3 ◄── ACK ──── sub
```

Cada broker entrega aos seus subscribers interessados e passa ao vizinho seguinte;
o broker3 não tem mais vizinhos, por isso pára aí. Uma subscrição feita a meio da
execução, num broker distante, passa a receber logo a partir daí: as publicações já
chegam a todos os brokers, basta o filtro existir no broker local.

**Tabela de encaminhamento:** não é precisa. O "próximo salto" de uma publicação é
sempre "todos os vizinhos menos o de onde veio"; só os filtros dos subscribers
locais são consultados (o mesmo dicionário `filtro → qos` das Fases 1–3).

### 9.4 Fiabilidade entre brokers

- Cada vizinho tem o seu contador de `transmission_id`, os seus pendentes, a sua
  retransmissão a cada 250 ms e o seu ACK, **exatamente como um subscriber**: entre
  brokers as publicações viajam sempre de forma fiável;
- o `message_id`, o tópico e o payload seguem inalterados; o `session_id` e o
  `transmission_id` são os do salto;
- **garantia entre brokers:** a do fluxo (G1 segue como G1, G2 como G2). Cada
  broker aplica depois, aos seus subscribers, `min(qos do fluxo, maior qos dos filtros)`;
- **G2 em vários saltos:** um broker não reencaminha repetições de um PUBLISH G2
  (mesmo tópico e `message_id`) vindas do mesmo emissor, e responde-lhes só com ACK.
  O subscriber final elimina qualquer duplicado que ainda chegue.

### 9.5 Vizinho que deixa de confirmar

Igual a um subscriber: ao fim de `evict_after` segundos sem ACKs, havendo pendentes,
a sessão é fechada e descartam-se os pendentes desse vizinho. O broker que tinha
iniciado a sessão volta a ligar-se (a cada 100 ms); assim que o WELCOME chega, as
novas publicações voltam a passar. As publicações que estavam pendentes para esse
vizinho perdem-se. Como não há subscrições propagadas, não há nada a ressincronizar.

### 9.6 Custo de cada ligação

- **Dados:** cada publicação atravessa **todas** as ligações da linha, haja ou não
  interessados do outro lado: na linha de três brokers, 2 PUBLISH e 2 ACK por
  publicação (mais as retransmissões, se houver perdas).
- **Controlo:** só o HELLO/WELCOME de cada sessão; as subscrições não geram tráfego
  entre brokers.
- **Alternativa (propagação de subscrições):** cada broker anunciaria aos vizinhos os
  filtros pedidos do seu lado (SUBSCRIBE/UNSUBSCRIBE entre brokers) e só enviaria uma
  publicação para onde houvesse interesse. Poupa dados quando há tópicos sem
  interessados, mas cada subscrição passa a viajar entre brokers (custo de controlo)
  e é mais complexa. Escolhemos o flooding por ser simples e correto; a propagação
  compensaria quando muitas publicações não têm interessados do outro lado, e deixa
  de compensar quando quase todos os tópicos são pedidos em todo o lado ou quando as
  subscrições mudam mais depressa do que chegam publicações.
- **Limite:** o *split horizon* só evita repetições porque a topologia é uma linha.
  Com um ciclo de brokers, seria preciso descartar publicações já vistas por
  (`tópico`, `message_id`) vindas de qualquer vizinho.
