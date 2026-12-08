# Percurso do código e processamento do protocolo

Este documento explica **como a implementação executa o protocolo**, seguindo o
caminho do código. Complementa [protocol.md](protocol.md), que é a especificação
do formato binário, e [clients.md](clients.md), que descreve a configuração e os
clientes. Os excertos foram retirados diretamente da implementação; omitem apenas
linhas sem impacto no fluxo explicado.

## 1. Arquitetura

O sistema é um *publish/subscribe* com um ou mais brokers. Cada papel é um processo
Python independente e usa sockets não bloqueantes com `selectors`; não há threads.

```text
                   SubControl (TCP, bidirecional e ordenado)
publisher   <-------------------------------> broker
subscriber  <-------------------------------> broker

                   EventCast (UDP, datagramas independentes)
publisher   -------- PUBLISH(tx=P) --------> broker
publisher   <---------- ACK(tx=P) ---------- broker
subscriber  <------- DELIVER(tx=S) --------- broker
subscriber  ---------- ACK(tx=S) ---------> broker
```

O TCP existe para estabelecer e controlar a sessão: `HELLO`, `WELCOME`,
`SUBSCRIBE`, `UNSUBSCRIBE`, `OK`, `ERROR` e `BYE`. O UDP transporta os eventos:
`PUBLISH`, `DELIVER` e `ACK`.

Esta separação é uma decisão de transporte. TCP fornece um fluxo de bytes
fiável, ordenado e com controlo de congestão, adequado às alterações de sessão
que não podem perder-se ou aplicar-se fora de ordem. Não preserva, porém,
fronteiras de mensagens: o protocolo acrescenta *framing*. UDP preserva cada
datagrama, mas pode perder, duplicar e reordenar datagramas; por isso EventCast
implementa ACK, retransmissão e, em G2, deduplicação. Não usar TCP para os dados
evita que uma perda para um subscriber retenha eventos posteriores destinados a
outros recetores (*head-of-line blocking*).

Cada salto tem o seu próprio espaço de IDs: `ACK(tx=7)` significa apenas que o
datagrama de ID 7 daquela sessão e salto foi aceite. Um `txid` de `PUBLISH` não é
o `txid` de um `DELIVER`, mesmo quando ambos representam o mesmo evento lógico.

O ponto de entrada escolhe a classe e o leitor de configuração corretos:

```python
implementations = {
    "broker": (Broker, load_broker_config),
    "publisher": (Publisher, load_publisher_config),
    "subscriber": (Subscriber, load_subscriber_config),
}
implementation, load_config = implementations[args.role]
process = implementation(args.id, load_config(args.config))
process.run()
```

O broker é o ponto de encaminhamento. Não há comunicação direta entre publisher
e subscriber. Na Fase 4, cada broker liga-se aos vizinhos dados pelas chaves
`peer` e reencaminha publicações para eles (secção 11).

## 2. Representação binária: dois cabeçalhos

Cada protocolo tem o seu cabeçalho fixo: **SubControl (TCP, 7 bytes)** e
**EventCast (UDP, 9 bytes)**. Os campos numéricos são *unsigned* e big-endian
(ordem de rede) e são empacotados e desempacotados com `struct`, a partir de
formatos definidos uma vez no topo de `protocol.py`. Os dois cabeçalhos começam
pelo mesmo byte, que junta o tipo (4 bits), o qos (2 bits) e 2 bits reservados a
zero. Em cada cabeçalho fixo só estão campos que fazem sentido para todas as
mensagens que o usam.

```python
CONTROL_HEADER = struct.Struct("!BHI")      # 1.º byte, comprimento, transmission_id  = 7 B
EVENT_HEADER = struct.Struct("!BII")        # 1.º byte, transmission_id, session_id   = 9 B
PUBLICATION_FIELDS = struct.Struct("!IBH")  # message_id, tam. do tópico, tam. do payload

first = (kind << 4) | (qos << 2)            # bits: o struct só trabalha com bytes inteiros

# SubControl: cabeçalho + corpo
_pack(CONTROL_HEADER, first, len(body), transmission_id) + body

# EventCast: cabeçalho + resto
_pack(EVENT_HEADER, first, transmission_id, session_id) + body
```

`_pack` chama `layout.pack(...)` e converte o `struct.error` de um valor que não
cabe no campo num `ProtocolError`.

| Cabeçalho | Bytes | Campo |
| --- | --- | --- |
| ambos | byte 0, bits 7–4 | tipo (`Kind`, 1–7 SubControl, 8–10 EventCast) |
| ambos | byte 0, bits 3–2 | qos (1 ou 2 em SUBSCRIBE/PUBLISH/DELIVER, 0 nos restantes) |
| ambos | byte 0, bits 1–0 | reservado, sempre 0 |
| SubControl | bytes 1–2 | comprimento do corpo em bytes |
| SubControl | bytes 3–6 | `transmission_id` |
| EventCast | bytes 1–4 | `transmission_id` |
| EventCast | bytes 5–8 | `session_id` |

O `transmission_id` identifica uma transmissão **num salto**. Não é o mesmo que
o `message_id`: o primeiro associa ACKs a um datagrama; o segundo identifica a
publicação lógica e mantém-se desde o publisher até ao subscriber.

Ao ler o primeiro byte, `_read_first_byte` valida o tipo (tem de existir e de
pertencer ao protocolo por onde chegou), os bits reservados e o qos coerente com o
tipo. No corpo, cada descodificador chama `Reader.finish()`: bytes residuais também
são erro, evitando aceitar extensões ou campos silenciosamente ignorados.

### TCP não preserva limites de mensagens

O comprimento do corpo, no cabeçalho SubControl, permite encontrar o fim de cada
mensagem sem delimitadores. Uma chamada `recv()` pode conter parte de uma mensagem
ou várias. `pop_control_frame` retira somente uma mensagem completa e mantém os bytes
restantes no `bytearray`:

```python
def pop_control_frame(buffer):
    if len(buffer) < CONTROL_HEADER_SIZE:
        return None
    kind, qos, size, transmission_id = read_control_header(buffer)
    end = CONTROL_HEADER_SIZE + size
    if len(buffer) < end:
        return None
    frame = ControlFrame(kind, qos, transmission_id, bytes(buffer[CONTROL_HEADER_SIZE:end]))
    del buffer[:end]
    return frame
```

Logo, fragmentação TCP não é tratada como erro: o processo espera pelos bytes em
falta. Depois de uma mensagem completa, o ciclo chama `pop_control_frame` novamente,
tratando coalescência de várias mensagens na mesma leitura. Um tipo EventCast a
chegar por TCP é um cabeçalho inválido e fecha a ligação.

Também não se pressupõe que `send()` envie uma mensagem inteira. Em sockets não
bloqueantes pode aceitar só um prefixo; o sufixo fica em `outgoing` até existir
novo `EVENT_WRITE`. Assim não se corta uma mensagem de controlo a meio. O limite de
1 MiB nas filas de controlo limita a memória acumulada por um par lento; no
broker, excesso de saída fecha apenas a sessão que o causou.

### UDP preserva o datagrama

Em UDP cada datagrama é exatamente uma mensagem EventCast, por isso o cabeçalho
EventCast não precisa de comprimento. `decode_datagram` lê o cabeçalho fixo; o ACK
não pode ter mais nada a seguir:

```python
def decode_datagram(data):
    if len(data) < EVENT_HEADER_SIZE:
        raise ProtocolError("truncated header")
    first, transmission_id, session_id = EVENT_HEADER.unpack_from(data)
    kind, qos = _read_first_byte(first, EVENT_KINDS, "EventCast")
    body = bytes(data[EVENT_HEADER_SIZE:])
    if kind == Kind.ACK and body:
        raise ProtocolError("ACK has no body")
    return EventFrame(kind, qos, transmission_id, session_id, body)
```

No PUBLISH e no DELIVER, `parse_publication` lê o cabeçalho variável — `message_id`
(4), tamanho do tópico (1), tamanho do payload (2) e o tópico — e depois o payload.
O tópico é controlo (o broker encaminha por ele), por isso faz parte do cabeçalho
variável. O datagrama tem de ter exatamente os bytes anunciados: a menos ou a mais,
é erro. A sessão não é repetida no objeto `Publication`: está no cabeçalho fixo
(`frame.session_id`).

```python
reader = Reader(frame.body)
message_id, topic_size, payload_size = reader.unpack(PUBLICATION_FIELDS)   # struct.unpack
topic = _decode_text(reader.take(topic_size))
payload = reader.take(payload_size)       # o payload não é desempacotado: são só bytes
reader.finish()
```

`Reader.unpack(layout)` tira os `layout.size` bytes seguintes (dando erro se não
houver bytes suficientes) e aplica `struct.unpack`.

O limite é `65507` bytes, o máximo de payload UDP IPv4. Na prática os payloads
devem ser pequenos para evitar fragmentação IP.

`recvfrom(MAX_DATAGRAM + 1)` deixa espaço para detetar e rejeitar datagramas acima
do máximo, em vez de aceitar acidentalmente um prefixo truncado. Um datagrama
malformado é descartado isoladamente; depois da validação binária ainda pode ser
descartado por corpo, sessão, papel ou origem inválidos.

## 3. Estabelecimento da sessão

Antes de qualquer evento UDP, o cliente abre TCP para `broker_control`, cria um
socket UDP local e anuncia a sua porta UDP no `HELLO`:

```python
self.udp = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
self.udp.bind((self.tcp.getsockname()[0], 0))
self.udp.setblocking(False)
self.selector.register(self.udp, selectors.EVENT_READ, "udp")
self._request(Kind.HELLO, hello_body(
    self.role, self.udp.getsockname()[1], self.client_id))
```

O porto `0` pede ao sistema operativo uma porta efémera. O corpo `HELLO` contém
`role:u8`, `data_port:u16` e `client_id:text`.

No broker, `HELLO` tem obrigatoriamente de ser a primeira mensagem TCP. O broker
associa a porta anunciada ao mesmo endereço IPv4 que abriu a ligação TCP, evitando
que um cliente registe arbitrariamente um endpoint de outra máquina:

```python
if client.role is None:
    if frame.kind != Kind.HELLO:
        raise ProtocolError("HELLO must be the first message")
    role, port, client_id = parse_hello(frame.body)
    if role == Role.BROKER and client.address[0] not in self.peer_ips:
        raise ProtocolError("not a configured peer")
    endpoint = (client.address[0], port)
```

Também proíbe IDs de cliente e endpoints UDP duplicados e cria um token aleatório
de 32 bits, não nulo e sem colisão entre sessões ativas:

```python
if any(c.client_id == client_id or c.endpoint == endpoint
       for c in self.sessions.values()):
    raise ProtocolError("client ID or UDP endpoint already in use")
session_id = secrets.randbits(32)
while not session_id or session_id in self.sessions:
    session_id = secrets.randbits(32)
```

Depois guarda a sessão e responde `WELCOME`. A resposta mantém o
`transmission_id` do `HELLO` para o cliente a poder correlacionar:

```python
client.session_id = session_id
self.sessions[session_id] = client
self._reply(client, Kind.WELCOME, frame.transmission_id,
            welcome_body(session_id, self.config.data_port, self.broker_id))
```

No TCP os IDs fazem correlação, não retransmissão: o próprio TCP volta a entregar
bytes enquanto a ligação existir. O cliente guarda cada pedido em `requests` com
tipo esperado e prazo. Uma resposta com ID não pendente é erro; `HELLO` só aceita
`WELCOME` e os restantes pedidos só aceitam `OK` vazio (ou `ERROR`). Isto impede
que uma resposta atrasada seja associada à operação errada.

O cliente só fica `ready` após receber e validar o `WELCOME`; assim aprende o
porto UDP do broker:

```python
session_id, data_port, broker_id = parse_welcome(frame.body)
self.session_id = session_id
self.data_address = (self.config.broker_control[0], data_port)
self.ready = True
self._session_ready(time.monotonic())
```

O broker só aceita UDP do cliente depois de esvaziar a saída TCP, o que garante
que o `WELCOME` foi escrito:

```python
if not client.outgoing:
    # WELCOME has actually been written before UDP is accepted.
    client.ready = client.role is not None
```

“Escrito” aqui significa aceite pelo buffer de envio do sistema operativo, não
que o cliente já leu o `WELCOME`; essa confirmação exigiria outra mensagem de
aplicação. Ainda assim elimina a corrida local de aceitar EventCast antes de
tentar entregar as credenciais da sessão. O cliente só começa EventCast após
descodificar um `WELCOME` válido, que é a barreira complementar.

Sequência mínima:

```text
Cliente                                Broker
  | -- TCP HELLO (tx=1, udp=40001) --> |
  | <-- TCP WELCOME (tx=1, session=S) -|
  | -- UDP PUBLISH / ACK ------------> |
  | <-- UDP DELIVER / ACK ------------ |
```

## 4. Sessão, origem e validação de UDP

Receber o `session_id` correto não é suficiente. Para cada datagrama o broker
confere simultaneamente a sessão, o papel, o estado e a origem IP/porto:

```python
@staticmethod
def _valid_sender(client, address, role):
    return (client is not None and client.ready and not client.closing
            and client.role == role and client.endpoint == address)
```

O `session_id` do cabeçalho EventCast escolhe o candidato; só depois esta
verificação permite encaminhar um `PUBLISH`:

```python
frame = decode_datagram(data)
client = self.sessions.get(frame.session_id)
if frame.kind == Kind.PUBLISH:
    if not self._valid_sender(client, address, Role.PUBLISHER):
        continue
    self._publish(client, frame.transmission_id, parse_publication(frame))
```

Para `ACK`, o `session_id` aponta para um subscriber e o ACK só remove a entrega
cujo `transmission_id` está efetivamente pendente:

```python
elif frame.kind == Kind.ACK:
    if not self._valid_sender(client, address, Role.SUBSCRIBER):
        continue
    if frame.transmission_id in client.pending:
        del client.pending[frame.transmission_id]
```

O cliente faz a verificação simétrica: descarta qualquer datagrama UDP que não
venha do endereço e porto aprendidos no `WELCOME`, ou que não traga o seu
`session_id` no cabeçalho.

```python
raw, source = self.udp.recvfrom(MAX_DATAGRAM + 1)
if source != self.data_address:
    continue
frame = decode_datagram(raw)
if frame.session_id == self.session_id:
    self._datagram(frame)
```

Isto evita aceitar tráfego casual ou ACKs de outra sessão, mas não é autenticação
criptográfica e não resolve cenários NAT.

O `session_id` é um token aleatório, mas viaja em claro: não há TLS, MAC ou
assinatura. Alguém que observe tráfego e consiga falsificar IP/porta pode injetar
datagramas. A associação ao IP/porta reduz erros e impede anunciar no `HELLO` o
endpoint de outra máquina, mas não autentica o emissor. A implementação é IPv4 e
assume que o endereço observado no TCP identifica também a origem UDP; NATs
assimétricos podem violar esse pressuposto.

## 5. Subscrições e seleção por tópico

Depois da sessão, o subscriber envia as subscrições configuradas. Cada pedido
TCP recebe um `transmission_id` de controlo e fica na tabela `requests` até obter
resposta ou exceder 10 segundos:

```python
txid = self.next_control_id
self.next_control_id += 1
self.outgoing.extend(encode_control(kind, txid, body, qos))
self.requests[txid] = (kind, time.monotonic() + CONTROL_TIMEOUT)
```

O broker guarda, por subscriber, um dicionário `filtro -> qos`:

```python
topic_filter = parse_filter(frame.body)
client.subscriptions[topic_filter] = frame.qos   # o qos vem no cabeçalho
self._reply(client, Kind.OK, frame.transmission_id)
```

`SUBSCRIBE` e `UNSUBSCRIBE` são ordenados no fluxo TCP daquele cliente: quando o
broker processa uma frame, todas as frames TCP anteriores dessa ligação já foram
processadas. Repetir `SUBSCRIBE` para o mesmo filtro substitui o QoS anterior; um
`UNSUBSCRIBE` de filtro ausente é idempotente. O `OK` confirma que a alteração já
foi aplicada no broker, não apenas enfileirada localmente. O subscriber atualiza
também a cópia local ao enviar o pedido, para decidir imediatamente se deve
registar uma entrega em voo.

Os tópicos de publicação têm três níveis, por exemplo
`north/station7/temperature`. Um filtro pode ser exato ou acabar em `/*`, com um
ou dois níveis antes do asterisco. Como os filtros são validados, a correspondência
é simples:

```python
def matches(topic, topic_filter):
    return topic.startswith(topic_filter[:-1]) if topic_filter.endswith("/*") else topic == topic_filter
```

`UNSUBSCRIBE` remove o filtro e também cancela retransmissões de mensagens que já
não interessam ao subscriber:

```python
client.subscriptions.pop(topic_filter, None)
for txid, pending in list(client.pending.items()):
    if not any(matches(pending.topic, f) for f in client.subscriptions):
        del client.pending[txid]
```

Se um `DELIVER` já estiver no socket quando o cancelamento acontece, o subscriber
não o escreve no log, mas confirma-o para impedir retransmissões desnecessárias.

Não existe uma barreira distribuída entre o TCP de controlo e UDP. Portanto, o
`OK` de `UNSUBSCRIBE` garante que o broker já não cria/retem entregas sem filtros
restantes, mas não que não haja datagramas antigos na rede. Confirmá-los liberta
o estado pendente que o broker possa ainda ter, sem voltar a produzir uma linha de
log após o cancelamento local.

## 6. Publicação e fan-out

O publisher usa uma heap para agendar fluxos independentes por `count` e `rate`.
Quando chega o instante de um evento, atribui **dois** identificadores:

```python
message_id, txid = self.next_message_id, self.next_transmission_id
self.next_message_id += 1
self.next_transmission_id += 1
payload = f"reading {generated + 1} of {flow.count}".encode("utf-8")
packet = publication_packet(Kind.PUBLISH, txid, self.session_id, flow.qos,
                            message_id, flow.topic, payload)
```

- `message_id`: identidade lógica do evento, preservada através do broker;
- `txid`: identidade desta transmissão publisher → broker, usada pelo ACK;
- `session_id`: token da sessão do publisher neste salto.

O publisher regista a publicação **antes** de a enviar (assim nenhuma entrega fica
com instante anterior à publicação), guarda o pacote para o poder retransmitir e
só regista a publicação na primeira geração:

```python
self._write_log(flow.topic, message_id)
self.pending[txid] = Pending(packet, now)
self._send_udp(packet)
```

O broker percorre os subscribers prontos e recolhe todos os QoS dos filtros que
correspondem. Um subscriber recebe **uma única entrega**, mesmo que vários filtros
correspondam ao tópico:

```python
guarantees = [qos for topic_filter, qos in subscriber.subscriptions.items()
              if matches(publication.topic, topic_filter)]
if not guarantees:
    continue
qos = min(publication.qos, max(guarantees))
```

O `max` escolhe a melhor subscrição aplicável e o `min` impede que o broker ofereça
uma garantia superior ao QoS da publicação. Por exemplo, publicação G2 e filtros
G1/G2 resulta em G2; publicação G1 e filtro G2 resulta em G1.

Para cada subscriber, o broker cria um `txid` de entrega independente e troca o
`session_id` pelo da sessão daquele subscriber:

```python
txid = subscriber.next_transmission_id
subscriber.next_transmission_id += 1
packet = publication_packet(
    Kind.DELIVER, txid, subscriber.session_id, qos,
    publication.message_id, publication.topic, publication.payload)
subscriber.pending[txid] = Pending(packet, publication.topic, now)
self._send_udp(packet, subscriber.endpoint)
```

Assim, numa mesma publicação para dois subscribers, tópico, payload e
`message_id` são iguais, mas `session_id` e `transmission_id` de cada `DELIVER`
são diferentes.

O fan-out não espera pelo I/O dos recetores: `sendto` é não bloqueante e cada
destino recebe uma entrada `Pending` independente. Um subscriber lento não adia
o ACK para o publisher nem a recuperação de outro subscriber. A ordem de criação
dos `DELIVER` segue normalmente a ordem de processamento de `PUBLISH`, mas UDP
não garante a ordem de chegada e não existe número de sequência nem buffer de
reordenação. A garantia é de aceitação/duplicação conforme QoS, não de entrega
ordenada.

## 7. ACK, retransmissão e QoS

Há dois saltos fiáveis independentes:

```text
publisher -- PUBLISH(tx=P) --> broker -- ACK(tx=P) --> publisher
broker    -- DELIVER(tx=S) --> subscriber -- ACK(tx=S) --> broker
```

O ACK ao publisher é enviado depois de o broker aceitar e processar o `PUBLISH`.
Não espera que os subscribers confirmem:

```python
# A publisher ACK means accepted by the broker, not all recipients finished.
self._send_udp(ack_packet(transmission_id, publisher.session_id), publisher.endpoint)
```

### G1: pelo menos uma vez

Para QoS 1, cada `PUBLISH` recebido é encaminhado, mesmo que seja a repetição do
mesmo datagrama. Consequentemente, perder o ACK do broker pode provocar uma nova
entrega lógica; perder o ACK do subscriber pode provocar um `DELIVER` repetido.

```python
identity = (publication.topic, publication.message_id)
if publication.qos == 1 or identity not in publisher.seen:
    # cria os DELIVER para todos os subscribers interessados
    ...
```

No subscriber G1, cada chegada interessada é escrita, incluindo repetidas:

```python
if interested and (publication.qos == 1 or identity not in self.seen):
    self._write_log(publication.topic, publication.message_id)
```

### G2: deduplicação em memória

Para QoS 2, o broker memoriza `(topic, message_id)` na sessão do publisher. Uma
repetição recebe ACK, mas não cria uma segunda entrega lógica:

```python
if publication.qos == 2:
    publisher.seen.add(identity)
```

O subscriber também memoriza essa identidade e escreve somente a primeira chegada
G2. Porém, confirma todas as cópias, inclusive duplicadas ou já canceladas:

```python
if interested and (publication.qos == 1 or identity not in self.seen):
    self._write_log(publication.topic, publication.message_id)
    if publication.qos == 2:
        self.seen.add(identity)
self._send_udp(ack_packet(frame.transmission_id, self.session_id))
```

O `flush` no `_write_log` ocorre antes do ACK. Portanto, receber um ACK de
subscriber significa que a linha de log correspondente já foi aceite pelo processo.

Com rigor, `flush()` transfere o buffer Python para o sistema operativo; não há
`fsync()`. O ACK indica aceitação pelo processo e visibilidade imediata no ficheiro
aberto, mas não durabilidade perante falha de energia/SO. Esta escolha evita que
I/O de disco síncrono atrase cada ACK.

### Retransmissão seletiva

O publisher reenvia cada `PUBLISH` ainda pendente a cada 250 ms, sem bloquear
novas publicações:

```python
for pending in self.pending.values():
    if now - pending.sent_at >= RETRY_INTERVAL:
        self._send_udp(pending.packet)
        pending.sent_at = now
```

O broker aplica a mesma regra, mas à tabela de pendentes de **cada subscriber**:

```python
for pending in client.pending.values():
    if now - pending.sent_at >= RETRY_INTERVAL:
        self._send_udp(pending.packet, client.endpoint)
        pending.sent_at = now
```

Como cada transmissão tem uma entrada própria, confirmar uma entrega não confirma
as outras. Várias publicações podem estar em trânsito ao mesmo tempo.

Cada reenvio reutiliza exatamente o pacote guardado: mesmo `session_id`,
`message_id`, `transmission_id`, tópico e payload. Um novo `txid` impediria que o
ACK de uma cópia anterior removesse o pendente; um novo `message_id` criaria outra
publicação lógica. O temporizador é por entrada, não bloqueia a geração seguinte,
logo há *pipelining*. Não existem *exponential backoff*, estimativa de RTT ou
janela de congestão; 250 ms é uma política fixa, não um mecanismo TCP equivalente.

## 8. Evicção, fecho e temporizadores

Um subscriber só é expulso se tiver pendentes e não fizer progresso de ACK durante
`evict_after`. O instante começa no primeiro pendente e só é renovado quando um
ACK válido remove realmente uma entrega:

```python
if frame.transmission_id in client.pending:
    del client.pending[frame.transmission_id]
    client.waiting_since = time.monotonic() if client.pending else None
```

O temporizador desconecta esse cliente sem bloquear os restantes:

```python
if now - client.waiting_since >= self.config.evict_after:
    self._disconnect(client)
    continue
```

Ao desconectar, o broker remove o mapeamento de sessão e limpa as estruturas que
não podem sobreviver ao fecho:

```python
self.sessions.pop(client.session_id, None)
client.ready = False
client.closing = True
client.waiting_since = None
client.pending.clear()
client.seen.clear()
client.subscriptions.clear()
```

Ao remover o mapeamento antes de fechar, PUBLISH ou ACK UDP atrasados deixam de
encontrar sessão válida e são descartados. Uma nova ligação do mesmo `client_id`
obtém outro `session_id` e não herda filtros, pendentes nem a tabela G2. `BYE` é
gracioso: desativa UDP, limpa estado e tenta responder `OK`; EOF/erro faz a mesma
limpeza sem confirmação. O cliente envia `BYE` no fecho apenas por melhor esforço
e não espera pelo `OK`, para que o encerramento não fique bloqueado.

`BYE` marca o cliente como em fecho, deixa de aceitar UDP e responde `OK`; EOF TCP
tem o mesmo efeito prático de limpar a sessão. O subscriber não tenta reconectar
após expulsão, para não voltar a consumir datagramas de uma sessão inválida.

Os prazos usam `time.monotonic()`, que não é afetado por alterações do relógio do
sistema. Os logs usam Unix em milissegundos, pois representam o instante observável
da publicação ou entrega.

| Temporizador | Valor | Função |
| --- | --- | --- |
| retransmissão UDP | 250 ms | reenvia datagramas ainda pendentes |
| tentativa TCP | 100 ms | permite arranque próximo dos papéis |
| sessão inicial | 10 s | falha se não chegar `WELCOME` válido |
| resposta de controlo | 10 s | falha pedido TCP sem resposta |
| ciclo do cliente | até 20 ms | trata TCP, UDP, agenda e prazos |
| ciclo do broker | até 50 ms | trata sockets, retries e expulsão |

## 9. Máquina de estados resumida

```text
Cliente
  iniciar -> ligar TCP -> enviar HELLO -> receber WELCOME -> ready
  ready publisher  -> gerar PUBLISH -> aguardar ACK / retransmitir -> drain -> fechar
  ready subscriber -> SUBSCRIBE/at -> receber DELIVER -> log/ACK -> fechar

Broker, por cliente
  aceitar TCP -> aguardar HELLO -> escrever WELCOME -> ready
  publisher ready  -> aceitar PUBLISH -> fan-out -> ACK ao publisher
  subscriber ready -> aceitar SUBSCRIBE/UNSUBSCRIBE; retransmitir DELIVER até ACK
  BYE/EOF/evicção -> remover sessão e limpar estado
```

`ready` não significa apenas “TCP ligado”. No cliente exige UDP local, `WELCOME`
validado e endpoint UDP do broker conhecido; no broker exige que `WELCOME` tenha
saído da fila TCP. Fecho ou desconexão revoga-o antes de datagramas futuros serem
aceites. Esta separação entre ligação e sessão impede dados durante o *handshake*.

## 10. Limites importantes da implementação

- A fiabilidade depende de a rede recuperar antes de `drain`, `duration` ou
  `evict_after`; perdas permanentes podem deixar eventos não confirmados.
- Não há persistência. Reiniciar publisher, broker ou subscriber perde sessões,
  pendentes e tabelas G2; G2 só evita duplicados durante a sessão em memória.
- Não há janela máxima de pendentes nem controlo de congestionamento. Uma carga
  elevada ou um subscriber parado pode aumentar a memória e atrasar temporizadores.
- O RTO é fixo em 250 ms: é simples e previsível, mas não se adapta a RTT ou carga.
- UDP pode reordenar datagramas; não há garantia de ordem entre `DELIVER`, nem de
  relação temporal entre o ACK ao publisher e a chegada de uma entrega.
- Um ACK não é cumulativo: confirma uma só entrada pelo seu `transmission_id`.
  ACKs duplicados, desconhecidos ou de origem/sessão inválida não confirmam outra
  transmissão nem renovam o prazo de evicção.
- A validação de origem IP/porto e `session_id` reduz tráfego inválido, mas não
  substitui autenticação, integridade criptográfica ou suporte NAT.
- Quando a sessão com um vizinho cai, as publicações pendentes para ele perdem-se;
  as seguintes voltam a passar quando a sessão é refeita.

## 11. Vários brokers (Fase 4)

O formato não muda: entre brokers usam-se as mesmas mensagens. Um vizinho é um
`Client` com `role = Role.BROKER`, e o broker trata-o **como um subscriber que quer
tudo**: recebe todas as publicações, menos as que vieram dele próprio (*flooding*
com *split horizon*).

**Quem abre a sessão.** Dos dois vizinhos, o de `(IP, porta de controlo)` menor:

```python
me = _order(config.bind, config.control_port)
self.to_dial = {peer: 0.0 for peer in config.peers if me < _order(*peer)}
```

`_dial_peers` liga-se a esses vizinhos (de novo a cada 100 ms se falhar ou cair) e,
quando a ligação TCP fica pronta, envia HELLO com role 3 (`transmission_id` 1). O
WELCOME do vizinho é tratado em `_peer_welcome`, que guarda o `session_id` e a porta
de dados dele. Do outro lado, o HELLO com role 3 só é aceite vindo do IP de um
`peer` configurado. SUBSCRIBE/UNSUBSCRIBE só são aceites de subscribers: as
subscrições nunca saem do broker onde foram feitas.

**Reencaminhamento (flooding).** `_publish` percorre subscribers **e** vizinhos. Um
vizinho recebe sempre a publicação, com a garantia do fluxo; um subscriber só a
recebe se tiver um filtro que corresponda:

```python
if dest is sender or dest.role not in RECEIVERS or not dest.ready or dest.closing:
    continue                                   # nunca de volta (split horizon)
if dest.role == Role.BROKER:
    qos, kind = publication.qos, Kind.PUBLISH  # flooding: o vizinho recebe tudo
else:
    guarantees = [qos for topic_filter, qos in dest.subscriptions.items()
                  if matches(publication.topic, topic_filter)]
    if not guarantees:
        continue
    qos, kind = min(publication.qos, max(guarantees)), Kind.DELIVER
```

Pendentes, retransmissão, ACK e expulsão são os mesmos de um subscriber. Quando a
sessão com um vizinho cai, `_disconnect` descarta os pendentes dele e, se fomos nós
a abrir a sessão, agenda uma nova tentativa; não há estado a ressincronizar.

Como os brokers estão em linha, o *split horizon* chega para cada publicação
atravessar cada ligação uma só vez. A alternativa, propagar subscrições entre
brokers para só enviar onde há interesse, poupa dados mas acrescenta controlo e
complexidade (ver [protocol.md §9.6](protocol.md)).

Os ensaios na topologia CORE, com perdas e capturas, estão descritos em
[core.md](core.md).
