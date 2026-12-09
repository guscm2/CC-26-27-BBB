# TP2 — Sistema de Vigilância e Alerta Ambiental

Implementação em Python 3, só com a biblioteca padrão: não é preciso instalar
pacotes nem aceder à Internet. O SubControl (TCP) estabelece sessões e trata as
subscrições; o EventCast (UDP) transporta publicações, entregas e confirmações.

Na raiz do projeto, em três terminais:

```sh
./run.sh broker --id broker1 --config "$PWD/configs/broker.conf"
./run.sh subscriber --id sub1 --config "$PWD/configs/subscriber.conf"
./run.sh publisher --id pub1 --config "$PWD/configs/publisher.conf"
```

O `run.sh` também pode ser invocado por caminho absoluto a partir de outra diretoria.
`--config` e `log` são caminhos absolutos, e a diretoria dos logs tem de existir.
Cada execução substitui os logs anteriores; guardar os resultados entre ensaios.

- [Formato das mensagens, byte a byte](docs/protocol.md)
- [Funcionamento dos clientes](docs/clients.md)
- [Percurso do código](docs/code-walkthrough.md)
- [Topologia e ensaios no CORE](docs/core.md)

## Entrega

O arquivo `CC-TP2-PL<Turno>-G<Grupo>.zip` tem na raiz `run.sh`, `src/` e, na
entrega final, `relatorio.pdf` (enunciado §8.1). Por exemplo, a partir da raiz:

```sh
zip -r CC-TP2-PL<Turno>-G<Grupo>.zip run.sh src configs docs README.md -x '*__pycache__*'
```

O `zip` conserva a permissão de execução do `run.sh`. Confirmar extraindo o
arquivo noutra diretoria e lançando os três papéis a partir daí.

## Estado

Fases 1 a 3 implementadas (sessão, G1 e G2 com perdas, expulsão, fan-out,
filtros sobrepostos, ações `at`) e Fase 4 (brokers vizinhos ligados por `peer`,
com flooding e split horizon). Configurações para o CORE em `configs/core/`,
uma pasta por fase (`fase1/` a `fase4/`); o procedimento de cada ensaio está em
[docs/core.md](docs/core.md).
