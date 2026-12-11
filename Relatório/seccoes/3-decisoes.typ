#import "../utils.typ": tabela

= Decisões de desenho <sec:decisoes>

Esta secção reúne as decisões de desenho, cada uma com a sua justificação e, quando
a houve, a alternativa que se pôs de parte. Os formatos e os mecanismos estão na
@sec:protocolos; aqui explica-se porque são assim. A @tab:decisoes resume-as.

#figure(
  text(size: 8pt, tabela((auto, 1fr, 1fr),
    ([Tema], [Decisão], [Alternativa posta de parte]),
    [Cabeçalhos], [um cabeçalho fixo por protocolo (7 e 9 bytes)], [um cabeçalho comum, com campos a zero],
    [Identificadores], [4 bytes, a partir de 1, sem dar a volta], [2 bytes com comparação circular],
    [Tópico], [texto no cabeçalho variável], [identificador numérico registado na sessão],
    [Fiabilidade], [_selective repeat_, sem janela, RTO fixo de 250 ms], [_stop-and-wait_; _go-back-N_; RTO adaptativo],
    [ACK ao publisher], [o broker aceitou (salto a salto)], [confirmação de ponta a ponta],
    [G2], [duplicados eliminados no subscriber, por (tópico, `message_id`)], [por `transmission_id`],
    [Garantia efetiva], [calculada no broker e enviada no 1.º byte], [calculada no subscriber],
    [Filtros sobrepostos], [uma cópia, decidida no broker], [uma cópia por filtro, descartada no recetor],
    [Expulsão], [prazo contado só com pendentes], [_keepalive_ periódico],
    [Vários brokers], [_flooding_ com _split horizon_], [propagação de subscrições],
  )),
  caption: [Resumo das decisões de desenho.],
) <tab:decisoes>

== Formato das mensagens

*Um cabeçalho fixo por protocolo.* Num cabeçalho fixo, cada campo tem de servir a
todas as mensagens que o usam, e o TCP e o UDP precisam de coisas diferentes. Só o
SubControl precisa de *comprimento*, porque o TCP é um fluxo de bytes e é o
comprimento que separa as mensagens; no UDP, cada datagrama já é uma mensagem. Só o
EventCast precisa de *`session_id`*, porque é com ele que se valida a origem de cada
datagrama, enquanto no TCP a própria ligação identifica a sessão. Um cabeçalho comum
obrigaria a levar sempre um destes campos a zero. Assim, o ACK é só o cabeçalho
EventCast, com 9 bytes e nenhum campo vazio, e os campos que só o PUBLISH e o DELIVER
usam (o `message_id` e os tamanhos) ficam no cabeçalho variável dessas duas
mensagens.

*Tipo e garantia no mesmo byte.* O 1.º byte junta o tipo (4 bits, para 10 tipos), a
garantia (2 bits) e 2 bits reservados a zero. A garantia é informação de controlo e
tem de chegar com cada entrega, porque é ela que diz ao subscriber se deve eliminar
duplicados; pô-la neste byte não custa nenhum byte extra. Os tipos são numerados em
conjunto nos dois protocolos, pelo que um tipo que chegue pelo transporte errado é
rejeitado. Lido em hexadecimal, o byte diz logo o que é a mensagem (`88` = PUBLISH
G2), o que torna a captura legível sem um dissetor.

*Identificadores de 4 bytes que nunca dão a volta.* Os contadores começam em 1 e,
se se esgotassem, a sessão terminaria em vez de reutilizar um valor. A 40 mensagens
por segundo, $2^32$ valores chegam para mais de três anos, muito acima de qualquer
sessão. Com 2 bytes, o contador daria a volta em menos de meia hora a esse ritmo, e
seria preciso comparar números de forma circular, com o risco de um ACK atrasado
confirmar uma transmissão nova com o mesmo número. Os três identificadores têm o
mesmo tamanho e âmbitos diferentes (@tab:ids): o `transmission_id` muda em cada
salto, e o `message_id` identifica a publicação de ponta a ponta.

*Tópico como texto, payload opaco.* O tópico é informação de controlo (é com ele que
o broker decide a quem entregar), por isso vai no cabeçalho variável, com o tamanho
num byte (até 255, mais do que qualquer tópico de três níveis). O payload vem depois,
com o tamanho em dois bytes, e o broker copia-o sem o ler. A alternativa seria
registar cada tópico na sessão e enviar só um número, o que pouparia 20 a 25 bytes
por datagrama, mas obrigaria a uma tabela por sessão e por salto e tornaria a captura
ilegível. Não há campo de versão nem número mágico: os três papéis saem do mesmo
arquivo, e um datagrama só é aceite se o tipo, os bits reservados, a garantia, o
tamanho e o `session_id` estiverem certos.

== Sessão e identificação

*A porta de dados no WELCOME.* O cliente só conhece o endereço de controlo do broker
(`broker_control`); anuncia a sua porta UDP no HELLO e recebe a do broker no WELCOME.
Assim, nenhuma porta está fixa no código, e entre brokers vizinhos o mesmo HELLO e
WELCOME servem para trocar as portas de dados. O cliente só envia UDP depois do
WELCOME, o que garante que a sessão existe antes do primeiro datagrama.

*`session_id` aleatório e validação da origem.* O broker escolhe o `session_id` ao
acaso (32 bits, com `secrets`), não nulo e diferente dos ativos. Com números
sequenciais, um datagrama atrasado de uma sessão antiga poderia ser aceite por uma
nova que recebesse o mesmo número. Além do `session_id`, o broker confere o papel e
o endereço de origem (o IP da ligação TCP e a porta anunciada no HELLO), e o cliente
só aceita datagramas do endereço de dados do broker. Isto separa as sessões que
partilham o socket UDP do broker; não é autenticação.

== Fiabilidade

*_Selective repeat_ com várias mensagens em trânsito.* O emissor não espera pelo ACK
de uma mensagem para enviar a seguinte: guarda cada transmissão por confirmar e
repete-a, com os mesmos bytes, ao fim de 250 ms sem ACK. Cada ACK confirma uma só
transmissão. Com _stop-and-wait_, cada perda pararia o fluxo durante 250 ms (a 40
publicações por segundo, dez ficariam à espera); com _go-back-N_, cada perda faria
repetir tudo o que se seguiu, já entregue. Com a retransmissão seletiva, só se
repete o que se perdeu: no ensaio 2.2, nenhuma das 135 retransmissões foi de um
DELIVER já confirmado (@sec:testes-fase2).

*Sem janela e com RTO fixo.* O número de mensagens em trânsito é limitado pelo ritmo
de publicação e, para um destino que deixa de responder, pelo prazo de expulsão, que
acaba por descartar os seus pendentes. Por isso não se pôs uma janela máxima, nem
controlo de congestionamento. O RTO de 250 ms é fixo: na rede dos ensaios, o RTT é
inferior a 1 ms, pelo que um RTO adaptativo (à maneira do TCP) daria valores muito
mais baixos sem ganho que se visse, e um valor fixo torna o comportamento previsível
e fácil de medir na captura. O custo é que uma perda atrasa essa entrega pelo menos
250 ms, e que numa rede com RTT acima desse valor haveria retransmissões
desnecessárias.

*O ACK do broker ao publisher quer dizer "aceite".* O broker confirma cada PUBLISH
assim que o aceita e passa a ser responsável por o entregar, com uma retransmissão
própria para cada destino. A alternativa, confirmar só quando todos os subscribers
tivessem recebido, prenderia o publisher ao subscriber mais lento, obrigá-lo-ia a
saber quantos subscribers existem (não sabe) e deixaria de fazer sentido com vários
brokers. É por isso que o publisher pode terminar antes do fim do `drain` assim que
tudo está confirmado.

== Garantias e duplicados

*G2: eliminação de duplicados no subscriber, por tópico e `message_id`.* O
subscriber guarda os pares (tópico, `message_id`) que já registou e, em G2, não volta
a registar um par repetido, mas confirma-o, para o broker parar de o retransmitir.
Usa-se este par, e não o `transmission_id`, porque é o único identificador que não
muda pelo caminho: uma retransmissão do publisher ou um segundo salto entre brokers
geram `transmission_id` novos para a mesma publicação. Em G1 não há tabela, como o
enunciado pede, e a diferença entre os dois níveis é uma só condição no subscriber.
O broker guarda também os pares G2 já recebidos de cada emissor, para não gerar
entregas novas quando o publisher repete um PUBLISH cujo ACK se perdeu; a garantia
final continua a ser a do subscriber. Antes de enviar o ACK, o subscriber escreve a
linha no registo e faz _flush_: uma publicação confirmada está sempre no registo. O
custo é que estas tabelas crescem com o número de publicações e vivem só em memória,
o que basta para sessões com duração limitada como as do enunciado.

*Garantia efetiva calculada no broker.* A garantia de uma entrega é a mais fraca
entre a do fluxo e a mais forte dos filtros do subscriber que correspondem ao tópico.
O subscriber sabe a garantia dos seus filtros, mas não a do fluxo; o broker sabe as
duas. Por isso é o broker que a calcula e a envia no 1.º byte do DELIVER (`94` ou
`98`), e o subscriber só tem de a ler.

*Uma só cópia com filtros sobrepostos, decidida no broker.* Para cada publicação, o
broker junta todos os filtros de um subscriber que lhe correspondem e envia um só
DELIVER, com a garantia mais forte deles, sem passar a do fluxo. Decidir no recetor obrigaria a enviar um
datagrama por filtro e a descartar os excedentes depois de terem atravessado a rede;
decidir no broker poupa esses datagramas, e vê-se na captura (@fig:f3-fanout): o
sub2, com dois filtros, recebe um DELIVER por publicação, como o sub1.

*Correspondência de tópicos.* O broker guarda, por subscriber, um dicionário
`filtro → qos`. Como um filtro só pode ter o carácter universal no fim (`/*`), a
correspondência é uma comparação de texto: igualdade, ou o tópico começar pelo
filtro sem o `*`. Para cada publicação, o broker percorre os subscribers e os seus
filtros. Uma árvore por níveis ou uma tabela indexada por prefixo só compensariam com
milhares de filtros; com algumas dezenas, a lista é mais simples e igualmente rápida.

== Expulsão, cancelamento e fecho

*O prazo de expulsão só conta com pendentes.* O enunciado define o `evict_after`
como o tempo sem confirmar nada _havendo algo por entregar_. O broker começa a contar
no primeiro pendente de um destino e recomeça a cada ACK; sem pendentes, não conta.
Assim, um subscriber que não recebe nada porque nada lhe interessa nunca é expulso,
sem ser preciso um _keepalive_ periódico, que geraria tráfego só para provar que o
subscriber está vivo. Ao expulsar, o broker fecha a ligação TCP e descarta a sessão,
os filtros e os pendentes, e o subscriber, ao ver a ligação fechada, termina sem
registar mais nada, nem o que tinha em fila (@sec:testes-fase2).

*O cancelamento leva os pendentes do tópico.* Um UNSUBSCRIBE retira o filtro e as
transmissões pendentes de tópicos que deixaram de interessar ao subscriber. É o que
garante que, depois do OK, não segue nenhum datagrama desse tópico para ele, como a
§8.2 pede; o custo é que uma publicação perdida mesmo antes do cancelamento já não é
repetida (@sec:testes-fase3). Do lado do subscriber, um DELIVER de um filtro já
cancelado que ainda estivesse a caminho é confirmado, mas não registado.

*BYE sem esperar resposta.* No fim, o cliente envia o BYE e fecha logo a ligação. O
broker liberta a sessão quando recebe o BYE ou quando vê a ligação fechar, e o
processo não depende de nada que viesse depois; esperar pelo OK só atrasaria o fim.
A consequência, visível nas capturas, é que o OK chega a um socket fechado e é
respondido com RST (@sec:testes-fase1).

== Vários brokers

*Os mesmos dois protocolos, sem tipos novos.* Entre vizinhos correm as mesmas
mensagens: quem abre a sessão envia um HELLO com o papel 3, e as publicações seguem
em PUBLISH e são confirmadas por ACK, salto a salto, com a garantia do fluxo. Para um
broker, um vizinho é uma sessão que recebe publicações (como um subscriber) e as
envia (como um publisher), com os mesmos pendentes, retransmissões e expulsão; não
foi preciso acrescentar nada aos cabeçalhos.

*Abre a sessão o de menor endereço.* Se ambos os vizinhos se tiverem como `peer`,
abre a sessão o de menor (IP, porta de controlo), e o outro espera. Cada broker
decide sozinho, só com a sua configuração, e nunca há duas sessões entre o mesmo par.
Se a sessão cair, quem a abriu volta a tentar a cada 100 ms; um vizinho que deixa de
confirmar é expulso como um subscriber, e as publicações pendentes para ele
perdem-se, mas as seguintes voltam a passar logo que a sessão é refeita.

*_Flooding_ com _split horizon_.* Cada broker entrega cada publicação aos seus
subscribers interessados e envia-a a todos os vizinhos, exceto àquele de onde veio.
Não há tabela de encaminhamento a manter, as subscrições não saem do broker onde são
feitas, e uma subscrição feita a meio da execução, num broker distante, recebe a
partir daí sem esperar por nenhuma propagação, porque as publicações já chegam a
todos os brokers. Com os brokers em linha, o _split horizon_ basta para que cada
publicação atravesse cada ligação uma só vez; num anel de brokers seria preciso
descartar as publicações já vistas, por (tópico, `message_id`).

*Quando compensaria propagar subscrições.* O custo do _flooding_ é que uma
publicação sem interessados do outro lado de uma ligação a atravessa na mesma, com o
seu ACK: no ensaio 4.1, 250 PUBLISH e 250 ACK a mais por ligação, 25 % acima do
mínimo (@tab:f4-custo). Propagar as subscrições pouparia esses datagramas, à custa de
levar cada SUBSCRIBE e UNSUBSCRIBE a todas as ligações, de guardar em cada broker uma
tabela de filtros por vizinho e de manter essa tabela coerente quando uma sessão cai.
Compensa quando uma fração grande das publicações não tem interessados do outro lado
e as subscrições mudam pouco: cada subscrição custa umas poucas mensagens por ligação
e poupa, a partir daí, dois datagramas por cada publicação que deixa de atravessar a
ligação. Deixa de compensar quando quase todos os tópicos são pedidos em todos os
brokers (nada a poupar) ou quando as subscrições mudam mais depressa do que chegam
publicações. Agregar filtros (anunciar `north/*` em vez de vários `north/stationN/*`)
reduziria o controlo, à custa de enviar publicações que nenhum filtro exato pedia.
