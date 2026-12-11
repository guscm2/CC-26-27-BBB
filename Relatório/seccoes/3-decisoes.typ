= Decisões de desenho <sec:decisoes>

Esta secção justifica as decisões de desenho e, quando a houve, a alternativa que se
pôs de parte. O que cada mensagem e cada mecanismo fazem está na @sec:protocolos.

== Formato das mensagens

*Um cabeçalho fixo por protocolo.* Num cabeçalho fixo, cada campo tem de servir a
todas as mensagens que o usam, e o TCP e o UDP precisam de coisas diferentes. Só o
SubControl precisa de comprimento, porque o TCP é um fluxo de bytes e é o comprimento
que separa as mensagens; no UDP, cada datagrama já é uma mensagem. Só o EventCast
precisa de `session_id`, para validar a origem de cada datagrama, porque no TCP a
própria ligação identifica a sessão. Um cabeçalho comum levaria sempre um destes
campos a zero. Pela mesma razão, o `message_id` e os tamanhos, que só o PUBLISH e o
DELIVER usam, ficam no cabeçalho variável, e o ACK tem só 9 bytes, sem nenhum campo
vazio.

*Tipo e garantia no mesmo byte.* A garantia tem de chegar com cada entrega, porque é
ela que diz ao subscriber se deve eliminar duplicados; no 1.º byte, ao lado do tipo,
não custa nenhum byte extra. Numerar os tipos em conjunto nos dois protocolos permite
rejeitar uma mensagem que chegue pelo transporte errado, e torna o byte legível numa
captura sem dissetor (`88` = PUBLISH G2).

*Tamanho dos campos.* O comprimento do SubControl tem 2 bytes porque o maior corpo
(um WELCOME com um identificador de 255 bytes) tem 262. Os identificadores têm 4
bytes e nunca dão a volta: a 40 mensagens por segundo, $2^32$ valores chegam para mais
de três anos. Com 2 bytes, o contador daria a volta em menos de meia hora a esse ritmo,
e seria preciso comparar números de forma circular, com o risco de um ACK atrasado
confirmar uma transmissão nova com o mesmo número; por isso, se um contador se
esgotasse, a sessão terminaria em vez de reutilizar um valor.

*Tópico como texto, payload opaco.* O tópico é informação de controlo, porque é com
ele que o broker decide a quem entregar; por isso vai no cabeçalho variável, e o
payload, que o broker nunca lê, vai depois. Registar cada tópico na sessão e enviar só
um número pouparia 20 a 25 bytes por datagrama, mas obrigaria a uma tabela por sessão
e por salto e tornaria a captura ilegível. Não há campo de versão nem número mágico:
os três papéis saem do mesmo arquivo, e a validação do tipo, dos bits reservados, da
garantia, do tamanho e do `session_id` já denuncia dados que não são do protocolo.

== Sessão e identificação

*A porta de dados no WELCOME.* Com a porta de dados a chegar no WELCOME e a do
cliente no HELLO, nenhuma porta fica fixa no código, como o enunciado exige, e a
mesma troca serve, sem mudanças, para dois brokers vizinhos ficarem a saber a porta
de dados um do outro.

*`session_id` aleatório e validação da origem.* O `session_id` é escolhido ao acaso
(com `secrets`) porque, com números sequenciais, um datagrama atrasado de uma sessão
antiga poderia ser aceite por uma nova que recebesse o mesmo número. Validar também o
papel e o endereço de origem separa as sessões que partilham o socket UDP do broker.
Não é autenticação, que o enunciado não pede.

== Fiabilidade

*_Selective repeat_ com várias mensagens em trânsito.* Com _stop-and-wait_, cada
perda pararia o fluxo durante o tempo de retransmissão (a 40 publicações por segundo,
dez ficariam à espera); com _go-back-N_, cada perda faria repetir tudo o que se
seguiu, já entregue. Com a retransmissão seletiva e um ACK por transmissão, só se
repete o que se perdeu: no ensaio 2.2, nenhuma das 135 retransmissões foi de um
DELIVER já confirmado (@sec:testes-fase2).

*Sem janela e com RTO fixo.* O número de mensagens em trânsito já é limitado pelo
ritmo de publicação e, para um destino que deixa de responder, pelo prazo de
expulsão, que acaba por descartar os seus pendentes; por isso não se pôs uma janela
máxima, nem controlo de congestionamento. Na rede dos ensaios o RTT é inferior a
1 ms, pelo que um RTO adaptativo, à maneira do TCP, não traria ganho visível; um
valor fixo de 250 ms torna o comportamento previsível e fácil de medir na captura. O
custo é que cada perda atrasa essa entrega pelo menos 250 ms, e que, numa rede com RTT
acima desse valor, haveria retransmissões desnecessárias.

*O ACK do broker ao publisher quer dizer "aceite".* Confirmar só quando todos os
subscribers tivessem recebido prenderia o publisher ao subscriber mais lento,
obrigá-lo-ia a saber quantos subscribers existem e deixaria de fazer sentido com
vários brokers. Com a confirmação salto a salto, o broker fica responsável pela
entrega e o publisher pode terminar antes do fim do `drain` assim que tudo está
confirmado.

== Garantias e duplicados

*G2: duplicados eliminados no subscriber, por tópico e `message_id`.* O
`transmission_id` identifica um envio num salto, não a publicação: muda em cada
salto entre brokers, e uma publicação que um broker receba duas vezes (por se ter
perdido o ACK) seguiria com outro `transmission_id`. O par (tópico, `message_id`)
é o que o enunciado usa para identificar uma publicação, e não muda pelo caminho. Em G1 não há tabela, como o
enunciado pede, e a diferença entre os dois níveis é uma só condição no subscriber.
Uma repetição G2 é confirmada, mesmo sem ser registada, para o broker parar de a
retransmitir; e a linha é escrita no registo antes do ACK, para que uma publicação
confirmada esteja sempre no registo. A tabela do broker por emissor só evita gerar
entregas novas quando se perde um ACK ao publisher; a garantia final é a do
subscriber. O custo é que estas tabelas crescem com o número de publicações e vivem só
em memória, o que basta para sessões com duração limitada.

*Garantia efetiva calculada no broker.* O subscriber sabe a garantia dos seus
filtros, mas não a do fluxo; o broker sabe as duas. Por isso é o broker que a calcula
e a envia no 1.º byte, e o subscriber só a lê.

*Uma só cópia com filtros sobrepostos, decidida no broker.* Decidir no recetor
obrigaria a enviar um datagrama por filtro e a descartar os excedentes depois de
terem atravessado a rede; decidir no broker poupa esses datagramas, e vê-se na
captura (@fig:f3-fanout): o sub2, com dois filtros, recebe um DELIVER por
publicação, como o sub1.

*Correspondência de tópicos.* O broker guarda, por subscriber, um dicionário
`filtro → qos`. Como o carácter universal só pode estar no fim (`/*`), a
correspondência é uma comparação de texto: igualdade, ou o tópico começar pelo filtro
sem o `*`. Para cada publicação, o broker percorre os subscribers e os seus filtros.
Uma árvore por níveis ou uma tabela indexada por prefixo só compensariam com milhares
de filtros; com algumas dezenas, a lista é mais simples e igualmente rápida.

== Expulsão, cancelamento e fecho <sec:fecho>

*O prazo de expulsão só conta com pendentes.* O enunciado define o `evict_after`
como o tempo sem confirmar _havendo algo por entregar_. Contar só nessa situação faz
com que um subscriber que não recebe nada, porque nada lhe interessa, nunca seja
expulso, sem ser preciso um _keepalive_ periódico, que geraria tráfego só para provar
que o subscriber está vivo.

*O cancelamento leva os pendentes do tópico.* Retirar com o filtro os pendentes
desse tópico garante que, depois do OK, não segue nenhum datagrama desse tópico para o
subscriber, como a §8.2 pede. O custo é que uma publicação perdida mesmo antes do
cancelamento já não é repetida (@sec:testes-fase3).

*BYE sem esperar resposta.* No fim, o cliente envia o BYE e fecha logo a ligação. O
broker liberta a sessão quando recebe o BYE ou quando
vê a ligação fechar, e o cliente não depende de nada que viesse depois; esperar pelo
OK só atrasaria o fim do processo. A consequência, visível nas capturas, é que o OK
chega a um socket já fechado e o sistema operativo do cliente responde com RST.

== Vários brokers <sec:decisoes-brokers>

*Os mesmos dois protocolos, sem tipos novos.* Para um broker, um vizinho é uma
sessão que recebe publicações, como um subscriber, e as envia, como um publisher.
Reutilizar as mensagens, os pendentes, as retransmissões e a expulsão que já
existiam evitou acrescentar o que quer que fosse aos cabeçalhos. Entre brokers,
uma publicação viaja com a garantia do fluxo, e não com a dos subscribers, porque
um broker não sabe o que pedem os subscribers dos outros: é o broker de cada
subscriber que aplica, na entrega, a garantia efetiva.

*Abre a sessão o de menor endereço.* Se ambos os vizinhos se tiverem como `peer`,
cada um decide sozinho, só com a sua configuração, quem abre, e nunca há duas sessões
entre o mesmo par. É também quem abriu que a reabre se cair.

*_Flooding_ com _split horizon_.* Não há tabela de encaminhamento a manter nem
subscrições a propagar, e uma subscrição feita a meio da execução, num broker
distante, recebe a partir daí sem esperar por nenhuma propagação, porque as
publicações já chegam a todos os brokers. Com os brokers em linha, o _split horizon_
basta para cada publicação atravessar cada ligação uma só vez; num anel de brokers
seria preciso descartar as publicações já vistas, por (tópico, `message_id`).

*Quando compensaria propagar subscrições.* O custo do _flooding_ é que uma
publicação sem interessados do outro lado de uma ligação a atravessa na mesma, com o
seu ACK: no ensaio 4.1, 250 PUBLISH e 250 ACK a mais por ligação, 25 % acima do
mínimo (@tab:f4-custo). Propagar as subscrições pouparia esses datagramas, à custa de
levar cada SUBSCRIBE e UNSUBSCRIBE a todas as ligações, de guardar em cada broker uma
tabela de filtros por vizinho e de a manter coerente quando uma sessão cai. Compensa
quando uma fração grande das publicações não tem interessados do outro lado e as
subscrições mudam pouco: cada subscrição custa umas poucas mensagens por ligação e
poupa, a partir daí, dois datagramas por cada publicação que deixa de atravessar a
ligação. Deixa de compensar quando quase todos os tópicos são pedidos em todos os
brokers (nada a poupar) ou quando as subscrições mudam mais depressa do que chegam
publicações. Agregar filtros (anunciar `north/*` em vez de vários
`north/stationN/*`) reduziria o controlo, à custa de enviar publicações que nenhum
filtro exato pedia.
