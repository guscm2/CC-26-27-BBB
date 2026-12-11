= Introdução <sec:introducao>

A monitorização ambiental assenta em sensores dispersos, que publicam leituras
periódicas e eventos pontuais, e em vários centros de operação, cada um interessado
num subconjunto dessas leituras. O padrão que serve este cenário é a
publicação/subscrição: os publishers não conhecem os subscribers, os subscribers
declaram o que lhes interessa, e um broker faz a correspondência entre uns e outros.
Neste trabalho, proposto no enunciado @enunciado, construiu-se de raiz um sistema destes, com três papéis
(publisher, broker e subscriber) e dois protocolos binários desenhados pelo grupo: o
SubControl, sobre TCP, para a sessão e as subscrições, e o EventCast, sobre UDP, para
as publicações.

O cerne do trabalho está nas duas garantias de entrega. Em G1 (_at-least-once_),
toda a publicação chega a todos os subscribers interessados, e uma que chegue duas
vezes é registada duas vezes. Em G2 (_exactly-once_), o registo de cada subscriber
nunca tem a mesma publicação duas vezes. O MQTT @mqtt5 resolve um problema parecido,
mas apoia-se no TCP; aqui o plano de dados corre sobre UDP, pelo que a numeração, as
confirmações, a retransmissão, os temporizadores e a eliminação de duplicados são
implementados ao nível da aplicação. O sistema foi construído em quatro fases: uma
publicação de ponta a ponta; a fiabilidade numa rede que perde pacotes; vários
subscribers com G2; e três brokers ligados em linha.

O documento está organizado assim. A @sec:arquitetura descreve os processos, o estado
de cada um e como se ligam. A @sec:decisoes justifica as decisões de desenho, e a
@sec:protocolos especifica os dois protocolos: mensagens, mecanismos e
temporizadores. A @sec:sequencia acompanha duas execuções simuladas, com o valor de
cada campo. A @sec:testes apresenta os ensaios de cada fase no CORE, e a
@sec:conclusao resume o que foi feito e as limitações.
