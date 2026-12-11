= Conclusão <sec:conclusao>

O sistema cumpre o que cada uma das quatro fases pede, e os ensaios no CORE
(@sec:testes) mostram-no nos registos e nas capturas. Os três papéis arrancam pelo
`run.sh` a partir de qualquer diretoria, recebem a porta de dados pelo SubControl e
escrevem registos no formato e no relógio pedidos. Com 10 % de perda, o G1 entrega
todas as publicações, e a retransmissão seletiva repete só o que se perdeu; um
subscriber parado é expulso ao fim do `evict_after`, nem antes nem muito depois. Em
G2 nenhum registo tem uma publicação repetida, mesmo quando o broker a transmite
várias vezes; o fan-out, a seletividade, a cópia única com filtros sobrepostos e a
independência entre subscribers veem-se nos números e na captura. Com três brokers,
cada um liga-se só aos vizinhos, uma publicação chega a subscribers a dois brokers de
distância, incluindo os que subscrevem depois do arranque, e o custo de cada ligação
fica medido face ao mínimo.

As principais limitações são deliberadas e estão justificadas na @sec:decisoes. Não
há janela máxima nem controlo de congestionamento, e o RTO é fixo: numa rede com RTT
alto ou congestionada, o sistema retransmitiria sem necessidade. As tabelas de
duplicados do G2 crescem com o número de publicações e vivem só em memória, pelo que
não sobrevivem a um reinício. Quando um vizinho é expulso, as publicações pendentes
para ele perdem-se. O _flooding_ envia cada publicação a toda a linha de brokers, haja
ou não interessados, e o _split horizon_ só evita repetições porque os brokers estão
em linha. A validação da origem dos datagramas separa as sessões, mas não as protege
de um atacante.

Como trabalho futuro, o passo mais útil seria propagar as subscrições entre brokers,
com agregação de filtros, para que uma publicação só atravesse uma ligação se houver
interesse do outro lado; seguir-se-iam um RTO adaptativo e uma janela máxima por
destino.
