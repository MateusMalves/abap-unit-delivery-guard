# ABAP Unit — Delivery Guard Tests (SD)

Suíte de testes **ABAP Unit** (40 métodos de teste) sobre o guard de bloqueio de entrega do projeto anterior da trilha, [`abap-oo-order-delivery-guard`](https://github.com/MateusMalves/abap-oo-order-delivery-guard): três policies (crédito, cadastro/bloqueios, completude) compostas por um serviço que decide liberado / alerta / bloqueado para um pedido de venda.

Projeto da trilha SAP ABAP — degrau **ABAP Unit**. Júnior em SAP, não júnior em engenharia: a bagagem de testes de quem já escreve pytest há anos (fronteira, classe de equivalência, test double, teste de exceção) aplicada ao vocabulário do ABAP Unit, sem depender de tabela produtiva.

## O que está sendo provado

O desenho do degrau anterior separou **ler do SAP** (relatório fino, `SELECT` em `VBAK/VBAP/KNA1/KNVV/KNKK`) de **decidir** (policies recebem `ty_context` pronto e devolvem veredito). Este degrau cobra essa promessa: como a regra não lê tabela standard, cada teste monta o contexto à mão e prova a decisão isolada — determinístico, sem dado de cliente, sem sistema produtivo.

| Arquivo de teste | Métodos | O que cobre |
|---|---|---|
| `zcl_sd_credit_policy.clas.testclasses.abap` | 10 | Fronteiras do crédito sobre limite 1000: 899 aprova, 900 (= 90%) alerta, 1000 (= limite) alerta, 1000.01 bloqueia; sem limite / limite negativo alerta (nunca bloqueio inventado); limiar injetado no construtor; tabela de casos estilo `parametrize` |
| `zcl_sd_master_data_policy.clas.testclasses.abap` | 7 | Um teste por bloqueio gravado (`KNA1-LOEVM`, `KNVV-LIFSD`, `KNVV-AUFSD`, `VBAK-LIFSK`) + precedência quando vários coexistem |
| `zcl_sd_completeness_policy.clas.testclasses.abap` | 7 | Sem item / tudo rejeitado bloqueia, rejeição parcial aprova (fronteira total−1 × total), valor zero alerta, precedências sobre o alerta |
| `zcl_sd_order_guard.clas.testclasses.abap` | 16 | Guard isolado com **fake policy** (test double via interface): pior severidade vence nas duas ordens, todas as policies rodam mesmo após bloqueio (contador de chamadas), resumo ignora policy aprovada; guard composto com as policies reais; 6 contextos inválidos subindo `ZCX_SD_ORDER_INVALID` com o detalhe conferido |

## Conceitos demonstrados

- Classe de teste local `ltcl_*` no include de test classes da classe global (padrão abapGit: `<classe>.clas.testclasses.abap`), `FOR TESTING DURATION SHORT RISK LEVEL HARMLESS` — teste rápido, sem gravar nada, liberado para rodar em qualquer cliente
- `setup` como fixture: objeto sob teste novo a cada método; contexto saudável montado uma vez (`valid_context`) e cada teste altera **uma** variável — o equivalente ao fixture + override do pytest
- `CL_ABAP_UNIT_ASSERT`: `assert_equals` (com `msg` que diz o caso), `assert_true`/`assert_false`, `fail` no caminho que não deveria ser alcançado
- **Valor de fronteira e classe de equivalência**: o par que separa `>=` de `>` (900 alerta, 899 não), o centavo que separa alerta de bloqueio, limite zero e negativo na mesma classe (`<= 0`)
- **Test double sem framework de mock**: como o guard depende da interface `ZIF_SD_DELIVERY_POLICY`, o fake é uma classe local de ~20 linhas com severidade configurável e contador de chamadas — prova agregação sem arrastar a regra das policies reais junto
- **Teste de exceção**: `TRY/CATCH` capturando `ZCX_SD_ORDER_INVALID` e conferindo `mv_detail`; se a exceção não sobe, `fail()` derruba o teste — equivalente ao `pytest.raises(..., match=...)`
- **Tabela de casos** percorrida em `LOOP` com a mensagem do assert carregando o caso — o `pytest.mark.parametrize` do ABAP, sem esconder qual linha quebrou
- Assert no **código estável** (`reason_code`), não só na severidade: é o código que vai para log/relatório, então é ele que o teste protege

## Estrutura

```
src/
  zif_sd_delivery_policy.intf.abap               " contrato das policies (degrau OO)
  zcl_sd_policy_base.clas.abap                   " base abstrata
  zcl_sd_credit_policy.clas.abap                 " policy de crédito (KNKK)
  zcl_sd_master_data_policy.clas.abap            " policy de cadastro/bloqueios
  zcl_sd_completeness_policy.clas.abap           " policy de completude
  zcl_sd_order_guard.clas.abap                   " serviço que compõe e decide
  zcx_sd_order_invalid.clas.abap                 " exceção própria
  zcl_sd_credit_policy.clas.testclasses.abap     " 10 testes
  zcl_sd_master_data_policy.clas.testclasses.abap " 7 testes
  zcl_sd_completeness_policy.clas.testclasses.abap " 7 testes
  zcl_sd_order_guard.clas.testclasses.abap       " 16 testes + fake policy
EXPLICACAO.md                                    " conceito a conceito, ancorado em Python/SQL
abaplint.json                                    " lint estático
.github/workflows/abaplint.yml                   " CI: abaplint a cada push/PR
```

As classes de produção são as mesmas do degrau OO, incluídas aqui como sistema sob teste para o repositório ser autossuficiente (o relatório fino/ALV ficou lá; ele é borda de leitura, não regra). Nomes de arquivo no padrão abapGit, prontos para importar num sistema de prática.

## Validação — e o limite dela, dito plainamente

- Lint estático com [abaplint](https://abaplint.org): **0 issues** (local e na CI), 11 arquivos analisados, sintaxe ABAP 7.54.
- **Os testes não foram executados**: não há sistema SAP (produtivo nem de prática) neste ambiente, e ABAP Unit só roda dentro de um sistema SAP. A CI do GitHub roda o lint, **não** os testes — CI verde aqui significa código bem-formado, não suíte verde. Quem afirmar o contrário está vendendo o que não rodou.
- Com um sistema de prática: importar via abapGit, ativar as classes e rodar **Ctrl+Shift+F10** no ADT (Run As → ABAP Unit Test) sobre cada classe — ou sobre o pacote, para rodar as 40 de uma vez; **Ctrl+Shift+F11** roda com cobertura.

## Limitações conhecidas

- Sem execução em sistema real, um erro de ativação (ex.: tipo de campo divergente numa release específica) só apareceria na importação. Os tipos usados são os standard do SD (`VBAK`, `KNA1`, `KNVV`, `KNKK`) e a sintaxe é 7.54 conservadora.
- Cobertura é de **regra**, não de leitura: o `SELECT` que monta o contexto (relatório do degrau anterior) não tem teste aqui — testar leitura de tabela standard pede test double de banco (ex.: CDS test environment / SQL test double), que é assunto de degrau futuro, não deste.
- Os limiares e códigos são ilustrativos de estudo, não regra de nenhum cliente real.

> Honestidade de escopo: projeto de estudo da trilha SAP ABAP, de quem está em formação em SAP ABAP/CDS/RAP com experiência prévia longa em backend Python/banco/DevOps. Não executado em sistema SAP produtivo nem de prática.
