# EXPLICACAO — degrau 4: ABAP Unit sobre o delivery guard

Roteiro para replicar sozinho. Pré-requisito: o degrau 3 (OO) — as classes
`ZIF_SD_DELIVERY_POLICY`, as três policies, `ZCL_SD_ORDER_GUARD` e
`ZCX_SD_ORDER_INVALID` são as mesmas de lá, copiadas para cá como sistema
sob teste. Aqui não nasce regra nova; nasce a **prova** da regra.

A ideia central, numa frase: como a policy recebe `ty_context` pronto e
não lê tabela standard, o teste monta o contexto à mão e confere o
veredito — igual testar uma função pura em Python, sem banco, sem mock
de ORM, sem fixture de dados de cliente.

## Mapa Python → ABAP Unit

| pytest (o que você já faz) | ABAP Unit (este degrau) |
|---|---|
| `def test_algo():` | `METHODS algo FOR TESTING.` |
| classe `TestX` | `CLASS ltcl_x DEFINITION FINAL FOR TESTING ...` |
| fixture que cria o objeto | método `setup` (roda antes de cada teste) |
| `assert resultado == esperado` | `cl_abap_unit_assert=>assert_equals( exp = ... act = ... )` |
| `assert cond` / `assert not cond` | `assert_true` / `assert_false` |
| `pytest.raises(Erro, match="...")` | `TRY ... CATCH zcx_... INTO lo_ex` + assert no `mv_detail`, com `fail()` se não subir |
| `@pytest.mark.parametrize` | tabela de casos (`ty_cases`) percorrida em `LOOP` |
| fake/stub escrito à mão | classe local `lcl_fake_policy` implementando a interface |
| `pytest -q` | Ctrl+Shift+F10 no ADT (Run As → ABAP Unit Test) |
| `pytest --cov` | Ctrl+Shift+F11 no ADT (com cobertura) |

## Bloco 1 — onde o teste mora

Teste ABAP Unit de classe global é **classe local** no include de test
classes da própria classe (no ADT, a aba *Test Classes*). No abapGit isso
vira o arquivo `<classe>.clas.testclasses.abap` ao lado do
`<classe>.clas.abap`. Teste não viaja para produção: classe `FOR TESTING`
só existe em execução de teste.

O cabeçalho carrega duas declarações que o runner cobra:

```abap
CLASS ltcl_credit_policy DEFINITION FINAL
  FOR TESTING
  DURATION SHORT
  RISK LEVEL HARMLESS.
```

- `DURATION SHORT`: promete rodar em segundos. Se estourar, o runner avisa.
- `RISK LEVEL HARMLESS`: promete não gravar dado nem mexer em configuração.
  É o nível que qualquer cliente libera rodar. `DANGEROUS` = grava dado
  de aplicação; `CRITICAL` = mexe em customizing/sistema (e é o default
  se você omitir — por isso declarar sempre). Teste de regra pura é
  sempre `HARMLESS`; se o seu teste precisa gravar, o desenho está errado
  ou o teste não é unitário.

## Bloco 2 — fixture: contexto saudável + uma variável por teste

Cada arquivo de teste tem um `valid_context` que monta um pedido
saudável (limite 1000, exposição 0, pedido 100, 2 itens, cliente limpo).
Cada teste parte dele e muda **uma** coisa:

```abap
DATA(ls_context) = valid_context( ).
ls_context-credit_exposure = '800.00'.  " 800 + 100 = 900 = 90%
DATA(ls_result) = evaluate( ls_context ).
```

Por quê: se o teste falha, a causa é a variável que você mexeu, não um
contexto montado do zero com 13 campos onde qualquer um pode estar
errado. É o mesmo motivo de fixture com override no pytest. E o `setup`
cria a policy nova a cada método — teste não vaza estado para o próximo,
a ordem de execução dos métodos não é garantida e não pode importar.

## Bloco 3 — fronteira: onde o bug de `>=` vs `>` mora

A policy de crédito tem três cortes: sem limite (`<= 0`) alerta,
`>= 90%` do limite alerta, `> limite` bloqueia. Teste de "valor bem no
meio" não prova nenhum dos cortes. Os testes que provam:

- 899/1000 aprova, **900/1000 alerta** → o corte é `>=`, não `>`.
- **1000/1000 alerta**, 1000.01 bloqueia → o corte de bloqueio é `>`,
  não `>=`, e um centavo importa (dinheiro é `CURR`, não float).
- limite 0 e limite negativo caem no mesmo `NO_CREDIT_LIMIT` → mesma
  classe de equivalência (`<= 0`), dois representantes dela.

Em SQL você já faz isso sem pensar: testar `HAVING SUM(...) > 1000` com
soma exatamente 1000 é o caso que separa a query certa da errada. Aqui é
a mesma disciplina, aplicada a `IF`.

Repare que o assert confere **severidade + `reason_code` + `blocked`**,
não só "bloqueou ou não". O código é o contrato que vai para log e
relatório; se alguém renomear `CREDIT_EXCEEDED`, o teste quebra — e é
para quebrar.

## Bloco 4 — tabela de casos (o parametrize)

`boundary_table_driven` repete as fronteiras em forma de tabela:

```abap
DATA(lt_cases) = VALUE ty_cases(
  ( exposure = '799.99' exp_severity = ...c_ok      exp_code = 'OK' )
  ( exposure = '800.00' exp_severity = ...c_warning exp_code = 'CREDIT_NEAR_LIMIT' )
  ... ).
LOOP AT lt_cases INTO DATA(ls_case).
  ...
  cl_abap_unit_assert=>assert_equals(
    exp = ls_case-exp_code
    act = ls_result-reason_code
    msg = |exposure={ ls_case-exposure } código errado| ).
ENDLOOP.
```

Detalhe que separa tabela útil de tabela decorativa: o `msg` carrega o
caso. Sem isso, a falha diz "esperado X, veio Y" e você não sabe qual
linha quebrou — o mesmo problema de `parametrize` sem `ids`.

## Bloco 5 — test double: o guard testado sem as policies reais

O guard depende da **interface**, não das classes concretas (foi o
desenho do degrau 3). Então o teste injeta fakes:

```abap
CLASS lcl_fake_policy DEFINITION FINAL CREATE PUBLIC.
  PUBLIC SECTION.
    INTERFACES zif_sd_delivery_policy.
    DATA mv_calls TYPE i READ-ONLY.
    METHODS constructor IMPORTING iv_name TYPE string iv_severity TYPE i.
```

Com severidade controlada, dá para provar só a agregação: pior
severidade vence (nas duas ordens — bloqueio primeiro também bloqueia),
resumo ignora policy aprovada, e — o teste mais importante do arquivo —
**todas as policies rodam mesmo depois de um bloqueio**, provado pelo
contador `mv_calls` de cada fake. Sem contador, "rodou" seria achismo;
com contador, é fato. Em Python é o `assert fake.calls == 1` de um stub
escrito à mão, sem `unittest.mock`.

Interface pequena = fake trivial. Se o fake fosse difícil de escrever, o
problema seria o desenho da interface, não o teste. Esse é o termômetro.

Depois, dois testes compostos usam `create_default` com as policies
reais: pedido limpo libera, pedido com três problemas (um por policy)
bloqueia citando os três motivos. Unitário isolado prova a peça;
composto prova a fiação. Os dois, nessa ordem de quantidade.

## Bloco 6 — teste de exceção

Contexto inválido (sem `VBELN`, valor negativo, rejeitados > total) não
é bloqueio: é defeito de quem chamou, e sobe `ZCX_SD_ORDER_INVALID`. O
padrão de teste:

```abap
TRY.
    DATA(ls_decision) = lo_guard->evaluate( ls_context ).
    cl_abap_unit_assert=>fail( 'VBELN vazio deveria subir ...' ).
  CATCH zcx_sd_order_invalid INTO DATA(lo_ex).
    cl_abap_unit_assert=>assert_equals(
      exp = 'VBELN vazio'
      act = lo_ex->mv_detail ).
ENDTRY.
```

O `fail()` é a peça que muita gente esquece: sem ele, se a exceção
parar de subir um dia, o teste passa em silêncio — o pior tipo de verde.
É o `pytest.raises` feito à mão: o bloco precisa levantar, e o detalhe
precisa ser o detalhe certo, não qualquer exceção.

## Bloco 7 — precedência também é regra

Quando duas condições verdadeiras competem, quem vence é decisão de
negócio, e decisão sem teste vira acidente no primeiro refactor:

- cadastro eliminado vence todos os outros bloqueios (master data);
- sem item / tudo rejeitado vence o alerta de valor zero (completude);
- rejeição parcial (2 de 3) aprova; total (3 de 3) bloqueia.

Cada um tem teste nomeado pelo comportamento (`deleted_wins_over_all`),
não pelo método. Nome de teste é documentação que roda.

## O que esta suíte NÃO prova (e por quê)

- **Leitura do standard**: o `SELECT` que monta o contexto mora no
  relatório do degrau 3 e não tem teste aqui. Testar leitura pede
  double de banco (CDS test environment, SQL test double) — degrau
  futuro. Fingir que contexto montado à mão prova o `SELECT` seria
  mentira de cobertura.
- **Execução real**: sem sistema SAP neste ambiente, a suíte foi
  validada por lint estático (abaplint, 0 issues), não executada. Com
  sistema de prática: importar via abapGit, ativar, Ctrl+Shift+F10 na
  classe ou no pacote (40 testes), Ctrl+Shift+F11 para cobertura.
  CI verde no GitHub = lint, não suíte verde. Dito no README também.

## Roteiro de replicação (ordem sugerida)

1. Copie as classes do degrau 3 para um pacote `Z` de estudo.
2. Na aba *Test Classes* de `ZCL_SD_CREDIT_POLICY`, escreva
   `ltcl_credit_policy` com `setup` + `valid_context` e só o teste
   `approved_well_below_limit`. Rode (Ctrl+Shift+F10). Verde.
3. Quebre de propósito: troque `>=` por `>` no limiar da policy e rode
   de novo — sem o teste de fronteira, continua verde. Adicione
   `exactly_at_threshold_warns`, veja ficar vermelho, desfaça a quebra.
   Esse ciclo é a prova de que o teste protege algo.
4. Complete as fronteiras (899/900/1000/1000.01) e a tabela de casos.
5. Repita o padrão nas outras duas policies (branch + precedência).
6. No guard, escreva primeiro o fake, depois os testes de agregação;
   por último os de exceção e os compostos com `create_default`.
7. Confira: 40 testes, todos `SHORT`/`HARMLESS`, nenhum `SELECT` em
   arquivo de teste. Se algum teste seu precisar de tabela, pare —
   a regra vazou para a borda de leitura.
