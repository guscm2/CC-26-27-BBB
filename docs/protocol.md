# Protocolos SubControl e EventCast — formato binário

Os dois protocolos têm **dois tipos de mensagem, cada um com o seu cabeçalho fixo**:
as mensagens de **dados** (PUBLISH e DELIVER) e as mensagens de **controlo** (todas
as outras, incluindo o ACK). O SubControl corre sobre TCP (sessão, subscrições,
fecho) e o EventCast sobre UDP (publicações, entregas, confirmações). Tudo é
construído e lido byte a byte em `src/protocol.py`, sem bibliotecas de serialização.

## 1. Regras gerais

1. Os inteiros são **sem sinal e big endian** (ordem de rede).
2. Um **texto** (ID, tópico, filtro, motivo de erro) é **1 byte com o tamanho**
   seguido desses bytes em UTF-8, sem terminador. Máximo: 255 bytes.
   Exemplo: `"sub1"` → `04 73 75 62 31`.
   Exceção: o tópico de PUBLISH e DELIVER tem o tamanho no cabeçalho de dados
   (secção 2.3), por isso os seus bytes vêm sem prefixo.
3. Todos os **identificadores** (`transmission_id`, `session_id`, `message_id`)
   têm **4 bytes**. As **portas** têm 2 bytes.
4. Há dois tipos de mensagem, **de controlo** e **de dados**, cada um com o seu
   cabeçalho fixo (secção 2). O primeiro byte é igual nos dois e o tipo diz qual
   deles se segue.

Mensagem de **controlo** (HELLO, WELCOME, SUBSCRIBE, UNSUBSCRIBE, OK, ERROR, BYE, ACK):

```text
┌───────────────────────┬─────────────────────┐
│ cabeçalho de controlo │ cabeçalho variável  │
│ fixo (7 B)            │ (depende do tipo:   │
│                       │ campos de controlo) │
└───────────────────────┴─────────────────────┘
```

Mensagem de **dados** (PUBLISH, DELIVER):

```text
┌────────────────────┬────────────────────┬─────────┐
│ cabeçalho de dados │ cabeçalho variável │ payload │
│ fixo (16 B)        │ (tópico)           │ (opaco) │
└────────────────────┴────────────────────┴─────────┘
```

Toda a informação de controlo está no cabeçalho (fixo ou variável). O **payload**
é o único conteúdo opaco: o protocolo transporta-o sem o interpretar. Só existe
nas mensagens de dados.

## 2. Cabeçalhos

Há dois cabeçalhos fixos, um por tipo de mensagem. Ambos começam pelo mesmo byte
(tipo, qos, reservado), e é o **tipo** que diz qual dos dois se segue.

| Cabeçalho | Mensagens | Tamanho |
| --- | --- | --- |
| de controlo | HELLO, WELCOME, SUBSCRIBE, UNSUBSCRIBE, OK, ERROR, BYE, ACK | 7 bytes |
| de dados | PUBLISH, DELIVER | 16 bytes |

### 2.1 Primeiro byte (comum aos dois)

```text
┌────────┬───────┬───────────┐
│ tipo   │ qos   │ reservado │
│ 4 bits │ 2 bits│ 2 bits = 0│
└────────┴───────┴───────────┘
  bits 7–4  3–2     1–0
```

| Campo | Tamanho | Significado |
| --- | --- | --- |
| tipo | 4 bits | que mensagem é (tabela abaixo); 8 e 9 têm cabeçalho de dados, os outros de controlo |
| qos | 2 bits | garantia: 1 = G1, 2 = G2; 0 nos tipos sem garantia |
| reservado | 2 bits | sempre 0; se não for, a mensagem é rejeitada |

| Tipo | Valor | Transporte | Cabeçalho | qos no cabeçalho | 1.º byte |
| --- | --- | --- | --- | --- | --- |
| HELLO | 1 | TCP | controlo | 0 | `10` |
| WELCOME | 2 | TCP | controlo | 0 | `20` |
| SUBSCRIBE | 3 | TCP | controlo | 1 ou 2 (da subscrição) | `34` / `38` |
| UNSUBSCRIBE | 4 | TCP | controlo | 0 | `40` |
| OK | 5 | TCP | controlo | 0 | `50` |
| ERROR | 6 | TCP | controlo | 0 | `60` |
| BYE | 7 | TCP | controlo | 0 | `70` |
| PUBLISH | 8 | UDP | dados | 1 ou 2 (do fluxo) | `84` / `88` |
| DELIVER | 9 | UDP | dados | 1 ou 2 (efetivo) | `94` / `98` |
| ACK | 10 | UDP | controlo | 0 | `a0` |

**Leitura rápida do 1.º byte em hexadecimal:** o 1.º algarismo é o tipo; o 2.º é
`4` para G1, `8` para G2 e `0` sem qos (porque `01 00` = 4 e `10 00` = 8).
Os valores 0 e 11–15 do tipo estão livres (reservados para a Fase 4).

No código:

```python
primeiro = (tipo << 4) | (qos << 2)                 # construir
tipo, qos = primeiro >> 4, (primeiro >> 2) & 0b11   # ler
```

### 2.2 Cabeçalho de controlo (7 bytes)

Usado por todas as mensagens de controlo: no TCP, as de sessão, subscrição e
fecho; no UDP, o ACK.

```text
 byte 0                         bytes 1–2              bytes 3–6
┌────────┬───────┬───────────┐ ┌────────────────────┐ ┌──────────────────────┐
│ tipo   │ qos   │ reservado │ │ comprimento corpo  │ │ transmission_id      │
│ 4 bits │ 2 bits│ 2 bits = 0│ │ 16 bits            │ │ 32 bits              │
└────────┴───────┴───────────┘ └────────────────────┘ └──────────────────────┘
  bits 7–4  3–2     1–0
```

| Campo | Tamanho | Significado |
| --- | --- | --- |
| 1.º byte | 1 byte | tipo, qos e reservado (secção 2.1) |
| comprimento | 2 bytes | número de bytes do corpo (o que vem depois do cabeçalho) |
| transmission_id | 4 bytes | TCP: liga resposta a pedido. UDP: número de sequência que o ACK confirma |

### 2.3 Cabeçalho de dados (16 bytes)

Usado por PUBLISH e DELIVER, sempre em UDP.

```text
┌────────┬────────┬────────────┬─────────────────┬────────────┐
│ tipo   │ qos    │ reservado  │ transmission_id │ session_id │
│ 4 bits │ 2 bits │ 2 bits = 0 │ 32 bits         │ 32 bits    │
└────────┴────────┴────────────┴─────────────────┴────────────┘

┌────────────┬───────────────────┬────────────────────┐
│ message_id │ tamanho do tópico │ tamanho do payload │
│ 32 bits    │ 8 bits            │ 16 bits            │
└────────────┴───────────────────┴────────────────────┘
```

| Campo | Bytes | Tamanho | Significado |
| --- | --- | --- | --- |
| 1.º byte | 0 | 1 byte | tipo (8 = PUBLISH, 9 = DELIVER), qos (1 = G1, 2 = G2) e reservado (secção 2.1) |
| transmission_id | 1–4 | 4 bytes | número de sequência que o ACK confirma |
| session_id | 5–8 | 4 bytes | sessão do emissor (PUBLISH) ou do destinatário (DELIVER) nesse salto |
| message_id | 9–12 | 4 bytes | identificador da publicação, de ponta a ponta |
| tamanho do tópico | 13 | 1 byte | número de bytes do tópico (máximo 255) |
| tamanho do payload | 14–15 | 2 bytes | número de bytes do payload |

Depois do cabeçalho vêm o tópico (UTF-8, sem prefixo de tamanho) e o payload.
Não há campo `comprimento`: o datagrama tem de ter exatamente
`16 + tamanho do tópico + tamanho do payload` bytes.

### Porque estes tamanhos

- **tipo, 4 bits:** há 10 tipos e 4 bits dão 16 valores.
- **qos, 2 bits:** só existem os valores 1 e 2. É um indicador de estado, por
  isso vai no cabeçalho; é assim que o recetor sabe a garantia de cada entrega.
- **comprimento (controlo), 16 bits:** as mensagens de controlo são curtas (a
  maior leva um texto de até 255 bytes), por isso 16 bits chegam com folga e
  delimitam as mensagens no stream TCP.
- **tamanho do tópico, 8 bits:** é o mesmo limite de 255 bytes dos textos.
- **tamanho do payload, 16 bits:** o maior datagrama UDP tem 65507 bytes e 16 bits
  representam até 65535.
- **Sem `comprimento` no cabeçalho de dados:** o datagrama UDP já delimita a
  mensagem; os dois tamanhos explícitos servem para confirmar que o datagrama
  tem exatamente os bytes anunciados, nem mais nem menos.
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

### Mensagens de controlo

Cabeçalho de controlo (7 B) seguido do corpo:

| Mensagem | Corpo (pela ordem de transmissão) |
| --- | --- |
| HELLO | role (1) · porta UDP do cliente (2) · client_id (texto) |
| WELCOME | session_id (4) · porta UDP do broker (2) · broker_id (texto) |
| SUBSCRIBE | filtro (texto) |
| UNSUBSCRIBE | filtro (texto) |
| OK | vazio |
| ERROR | motivo (texto) |
| BYE | vazio |
| ACK | session_id (4) |

Roles: publisher = 1, subscriber = 2, broker = 3 (reservado para a Fase 4).

### Mensagens de dados

Cabeçalho de dados (16 B) seguido do tópico e do payload:

| Mensagem | Cabeçalho de dados, depois do transmission_id | Tópico | Payload |
| --- | --- | --- | --- |
| PUBLISH | session_id (4) · message_id (4) · tamanho do tópico (1) · tamanho do payload (2) | UTF-8, sem prefixo | `reading=N` |
| DELIVER | igual ao PUBLISH | igual | `reading=N` |

Todo o datagrama UDP leva o `session_id` da sessão do emissor ou do destinatário
nesse salto: no cabeçalho de dados (PUBLISH, DELIVER) ou no corpo (ACK).

### O payload

O payload é **o conteúdo que vem depois do tópico**, e o seu tamanho está no campo
tamanho do payload do cabeçalho de dados. O publisher gera um conteúdo sintético:
o texto `reading=` seguido do número da leitura **dentro daquele fluxo**
(1, 2, …, `count`), em UTF-8. Tem `8 + número de algarismos` bytes: `reading=1`
são 9 bytes, `72 65 61 64 69 6e 67 3d 31`.

O payload é opaco: o broker copia-o do PUBLISH para o DELIVER sem o ler, e nada
no protocolo (encaminhamento, ACK, retransmissão, deduplicação) depende do seu
conteúdo; só o tamanho é usado, para validar o datagrama. A publicação é
identificada pelo par tópico + `message_id`, que estão no cabeçalho (o
`message_id` no cabeçalho fixo de dados, o tópico no cabeçalho variável).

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

É assim que o cliente descobre a porta UDP do broker (só conhece `broker_control`).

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

### (7) PUBLISH — publisher → broker, UDP, 48 bytes

```text
88                  tipo 8 (PUBLISH), qos 2 → 1000 10 00
00 00 00 01         transmission_id = 1
00 00 00 11         session_id do publisher
00 00 00 01         message_id = 1
17                  tamanho do tópico = 23 bytes
00 09               tamanho do payload = 9 bytes
6e 6f … 79          tópico = "north/station7/humidity" (23 bytes)
72 65 61 64 69 6e 67 3d 31   PAYLOAD = "reading=1"
```

Cabeçalho de dados: 16 bytes. Total: 16 + 23 + 9 = 48 bytes, dos quais 9 são payload.

### (8) ACK — broker → publisher, UDP, 11 bytes

```text
a0  00 04  00 00 00 01  00 00 00 11     ACK do tx=1, sessão do publisher
```

Significa "o broker aceitou a publicação" e passou a ser responsável por a entregar.
Não significa que os subscritores já a receberam.

### (9) DELIVER — broker → subscriber, UDP, 48 bytes

```text
98                  tipo 9 (DELIVER), qos 2 (efetivo)
00 00 00 01         transmission_id = 1 ← contador do broker PARA ESTE subscriber
00 00 00 22         session_id ← agora é o do SUBSCRIBER
00 00 00 01         message_id = 1 ← igual ao do publisher
17                  tamanho do tópico = 23 ← igual
00 09               tamanho do payload = 9 ← igual
6e 6f … 79          tópico ← igual
72 65 61 64 69 6e 67 3d 31   payload ← igual (copiado sem ser lido)
```

### (10) ACK — subscriber → broker, UDP, 11 bytes

```text
a0  00 04  00 00 00 01  00 00 00 22     ACK do tx=1, sessão do subscriber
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
| `transmission_id` | cada emissor, contador próprio a partir de 1 | um salto | cabeçalho fixo (controlo ou dados) |
| `session_id` | o broker, aleatório, no WELCOME | uma sessão cliente ↔ broker | WELCOME, PUBLISH, DELIVER, ACK |
| `message_id` | o publisher, contador a partir de 1 | de ponta a ponta | PUBLISH, DELIVER e logs |

Contadores de `transmission_id`: os pedidos TCP de cada cliente (HELLO = 1,
SUBSCRIBE = 2, …); os PUBLISH do publisher; os DELIVER do broker, **um contador
por subscriber**. Respostas (WELCOME, OK, ERROR) e ACKs não têm contador:
repetem o `transmission_id` do que respondem ou confirmam.

O broker troca o `session_id` e o `transmission_id` ao encaminhar (no cabeçalho de
dados ficam em posições fixas, bytes 5–8 e 1–4); o `message_id`, o tópico, o
payload e os dois tamanhos chegam ao subscriber inalterados. O par tópico + `message_id`
identifica uma publicação, porque dois publishers nunca partilham um tópico.

## 6. Validação e mensagens truncadas

Uma mensagem é rejeitada se: o tipo não existir (0 ou 11–15), os bits reservados
não forem 0, o qos não for válido para o tipo (1/2 em SUBSCRIBE, PUBLISH, DELIVER;
0 nos outros), um campo terminar antes do fim, sobrarem bytes, um texto não for
UTF-8 válido, ou um tópico/filtro não cumprir as regras do enunciado.

- **UDP:** cada datagrama é exatamente uma mensagem, e o 1.º byte diz que cabeçalho
  esperar. Para PUBLISH e DELIVER (tipos 8 e 9) são precisos pelo menos 16 bytes e o
  tamanho tem de ser exatamente 16 + tamanho do tópico + tamanho do payload. Para
  as mensagens de controlo (no UDP, o ACK) são precisos pelo menos 7 bytes e o
  tamanho tem de ser 7 + comprimento. Um datagrama que não cumpra isto é
  descartado sem afetar outras sessões.
- **TCP:** o TCP pode partir ou juntar mensagens. Se ainda não chegaram os 7 bytes
  do cabeçalho ou o corpo todo, `pop_frame` **espera por mais bytes** (uma leitura
  parcial é normal num stream). Um cabeçalho inválido (incluindo um tipo de dados,
  8 ou 9, que só circula em UDP) fecha essa ligação; um corpo inválido num pedido
  completo recebe ERROR.

Um datagrama só é aceite pelo broker se a sessão, o papel e o IP/porta de origem
corresponderem ao que foi estabelecido no HELLO/WELCOME. O cliente só aceita UDP
vindo do IP/porta do broker aprendidos no WELCOME. Não é autenticação criptográfica.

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