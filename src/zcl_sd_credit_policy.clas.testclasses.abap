*&---------------------------------------------------------------------*
*& Testes ABAP Unit — ZCL_SD_CREDIT_POLICY
*&---------------------------------------------------------------------*
*& Degrau 4 da trilha (ABAP Unit). A policy de crédito é testada
*& isolada: nenhum SELECT, nenhuma tabela standard, nenhum sistema
*& produtivo. O contexto é montado à mão (valid_context) e cada
*& teste muda UMA variável — igual fixture + parametrize no pytest.
*&
*& Foco: valores de fronteira. A regra tem três cortes
*& (sem limite / >= 90% do limite / > limite) e é exatamente no
*& corte que bug de >= vs > se esconde. Por isso os testes
*& cobrem 899, 900, 1000 e 1000.01 sobre um limite de 1000.
*&
*& DURATION SHORT + RISK LEVEL HARMLESS: teste rápido e sem
*& efeito colateral (não grava nada) — pode rodar a qualquer
*& momento, inclusive em transporte/CI de sistema SAP.
*&---------------------------------------------------------------------*
CLASS ltcl_credit_policy DEFINITION FINAL
  FOR TESTING
  DURATION SHORT
  RISK LEVEL HARMLESS.

  PRIVATE SECTION.
    DATA mo_cut TYPE REF TO zcl_sd_credit_policy.

    METHODS setup.

    " Contexto saudável: limite 1000, exposição 0, pedido 100.
    " Cada teste parte daqui e altera só o que quer provar.
    CLASS-METHODS valid_context
      RETURNING
        VALUE(rs_context) TYPE zif_sd_delivery_policy=>ty_context.

    METHODS evaluate
      IMPORTING
        is_context       TYPE zif_sd_delivery_policy=>ty_context
      RETURNING
        VALUE(rs_result) TYPE zif_sd_delivery_policy=>ty_result.

    METHODS approved_well_below_limit FOR TESTING.
    METHODS just_below_threshold_ok FOR TESTING.
    METHODS exactly_at_threshold_warns FOR TESTING.
    METHODS exactly_at_limit_warns FOR TESTING.
    METHODS one_cent_above_limit_blocks FOR TESTING.
    METHODS exposure_alone_can_block FOR TESTING.
    METHODS no_credit_limit_warns FOR TESTING.
    METHODS negative_limit_warns FOR TESTING.
    METHODS custom_ratio_is_respected FOR TESTING.
    METHODS boundary_table_driven FOR TESTING.

ENDCLASS.


CLASS ltcl_credit_policy IMPLEMENTATION.

  METHOD setup.
    mo_cut = NEW #( ).
  ENDMETHOD.

  METHOD valid_context.
    rs_context = VALUE #(
      vbeln            = '0000001000'
      kunnr            = '0000002000'
      vkorg            = '1000'
      netwr            = '100.00'
      waerk            = 'BRL'
      item_count       = 2
      rejected_count   = 0
      customer_deleted = abap_false
      credit_limit     = '1000.00'
      credit_exposure  = '0.00' ).
  ENDMETHOD.

  METHOD evaluate.
    rs_result = mo_cut->zif_sd_delivery_policy~evaluate( is_context ).
  ENDMETHOD.

  METHOD approved_well_below_limit.
    DATA(ls_result) = evaluate( valid_context( ) ).

    cl_abap_unit_assert=>assert_equals(
      exp = zif_sd_delivery_policy=>c_ok
      act = ls_result-severity
      msg = 'Total 100 de limite 1000 deveria aprovar' ).
    cl_abap_unit_assert=>assert_equals(
      exp = 'OK'
      act = ls_result-reason_code ).
    cl_abap_unit_assert=>assert_false( ls_result-blocked ).
    cl_abap_unit_assert=>assert_equals(
      exp = 'CREDIT'
      act = ls_result-policy
      msg = 'Veredito precisa dizer qual policy falou' ).
  ENDMETHOD.

  METHOD just_below_threshold_ok.
    DATA(ls_context) = valid_context( ).
    ls_context-credit_exposure = '799.00'.  " 799 + 100 = 899 < 900

    DATA(ls_result) = evaluate( ls_context ).

    cl_abap_unit_assert=>assert_equals(
      exp = zif_sd_delivery_policy=>c_ok
      act = ls_result-severity
      msg = '899/1000 está abaixo do limiar de 90%' ).
  ENDMETHOD.

  METHOD exactly_at_threshold_warns.
    DATA(ls_context) = valid_context( ).
    ls_context-credit_exposure = '800.00'.  " 800 + 100 = 900 = 90%

    DATA(ls_result) = evaluate( ls_context ).

    cl_abap_unit_assert=>assert_equals(
      exp = zif_sd_delivery_policy=>c_warning
      act = ls_result-severity
      msg = 'No limiar exato já alerta (regra é >=, não >)' ).
    cl_abap_unit_assert=>assert_equals(
      exp = 'CREDIT_NEAR_LIMIT'
      act = ls_result-reason_code ).
    cl_abap_unit_assert=>assert_false(
      act = ls_result-blocked
      msg = 'Alerta não é bloqueio' ).
  ENDMETHOD.

  METHOD exactly_at_limit_warns.
    DATA(ls_context) = valid_context( ).
    ls_context-credit_exposure = '900.00'.  " 900 + 100 = 1000 = limite

    DATA(ls_result) = evaluate( ls_context ).

    cl_abap_unit_assert=>assert_equals(
      exp = zif_sd_delivery_policy=>c_warning
      act = ls_result-severity
      msg = 'Igual ao limite alerta; só acima bloqueia' ).
    cl_abap_unit_assert=>assert_false( ls_result-blocked ).
  ENDMETHOD.

  METHOD one_cent_above_limit_blocks.
    DATA(ls_context) = valid_context( ).
    ls_context-credit_exposure = '900.01'.  " 900.01 + 100 = 1000.01

    DATA(ls_result) = evaluate( ls_context ).

    cl_abap_unit_assert=>assert_equals(
      exp = zif_sd_delivery_policy=>c_block
      act = ls_result-severity
      msg = 'Um centavo acima do limite já bloqueia' ).
    cl_abap_unit_assert=>assert_equals(
      exp = 'CREDIT_EXCEEDED'
      act = ls_result-reason_code ).
    cl_abap_unit_assert=>assert_true( ls_result-blocked ).
  ENDMETHOD.

  METHOD exposure_alone_can_block.
    " Pedido de valor zero, mas recebíveis já estouram o limite:
    " a soma é que manda, não o valor isolado do pedido.
    DATA(ls_context) = valid_context( ).
    ls_context-netwr = '0.00'.
    ls_context-credit_exposure = '1500.00'.

    DATA(ls_result) = evaluate( ls_context ).

    cl_abap_unit_assert=>assert_equals(
      exp = 'CREDIT_EXCEEDED'
      act = ls_result-reason_code ).
  ENDMETHOD.

  METHOD no_credit_limit_warns.
    " KLIMK = 0 (sem cadastro em KNKK): alerta, nunca bloqueio
    " inventado. Ausência de dado não é prova de inadimplência.
    DATA(ls_context) = valid_context( ).
    ls_context-credit_limit = '0.00'.

    DATA(ls_result) = evaluate( ls_context ).

    cl_abap_unit_assert=>assert_equals(
      exp = zif_sd_delivery_policy=>c_warning
      act = ls_result-severity ).
    cl_abap_unit_assert=>assert_equals(
      exp = 'NO_CREDIT_LIMIT'
      act = ls_result-reason_code ).
    cl_abap_unit_assert=>assert_false( ls_result-blocked ).
  ENDMETHOD.

  METHOD negative_limit_warns.
    " Limite negativo é dado impossível de cadastro; cai na mesma
    " classe de equivalência do zero (<= 0), não em bloqueio.
    DATA(ls_context) = valid_context( ).
    ls_context-credit_limit = '-500.00'.

    DATA(ls_result) = evaluate( ls_context ).

    cl_abap_unit_assert=>assert_equals(
      exp = 'NO_CREDIT_LIMIT'
      act = ls_result-reason_code ).
  ENDMETHOD.

  METHOD custom_ratio_is_respected.
    " Limiar injetado no construtor: com 50%, total 600/1000
    " alerta; com o default de 90%, o mesmo contexto aprova.
    " Prova que a configuração entra de fora, não está enterrada.
    DATA(ls_context) = valid_context( ).
    ls_context-credit_exposure = '500.00'.  " 500 + 100 = 600

    DATA(lo_strict) = NEW zcl_sd_credit_policy(
      iv_warning_ratio = '0.50' ).
    DATA(ls_strict) =
      lo_strict->zif_sd_delivery_policy~evaluate( ls_context ).
    cl_abap_unit_assert=>assert_equals(
      exp = 'CREDIT_NEAR_LIMIT'
      act = ls_strict-reason_code
      msg = 'Com limiar de 50%, 600/1000 deveria alertar' ).

    DATA(ls_default) = evaluate( ls_context ).
    cl_abap_unit_assert=>assert_equals(
      exp = 'OK'
      act = ls_default-reason_code
      msg = 'Com limiar default de 90%, 600/1000 aprova' ).
  ENDMETHOD.

  METHOD boundary_table_driven.
    " Mesmo desenho do pytest.mark.parametrize: tabela de casos
    " (total esperado -> severidade/código) percorrida num LOOP.
    " A msg de cada assert carrega o caso, senão a falha não diz
    " QUAL linha da tabela quebrou.
    TYPES: BEGIN OF ty_case,
             exposure      TYPE string,
             exp_severity  TYPE i,
             exp_code      TYPE string,
           END OF ty_case.
    TYPES ty_cases TYPE STANDARD TABLE OF ty_case WITH EMPTY KEY.
    DATA(lt_cases) = VALUE ty_cases(
      ( exposure = '0.00'    exp_severity = zif_sd_delivery_policy=>c_ok
        exp_code = 'OK' )
      ( exposure = '799.99'  exp_severity = zif_sd_delivery_policy=>c_ok
        exp_code = 'OK' )
      ( exposure = '800.00'  exp_severity = zif_sd_delivery_policy=>c_warning
        exp_code = 'CREDIT_NEAR_LIMIT' )
      ( exposure = '900.00'  exp_severity = zif_sd_delivery_policy=>c_warning
        exp_code = 'CREDIT_NEAR_LIMIT' )
      ( exposure = '900.01'  exp_severity = zif_sd_delivery_policy=>c_block
        exp_code = 'CREDIT_EXCEEDED' ) ).

    LOOP AT lt_cases INTO DATA(ls_case).
      DATA(ls_context) = valid_context( ).
      ls_context-credit_exposure = ls_case-exposure.
      DATA(ls_result) = evaluate( ls_context ).

      cl_abap_unit_assert=>assert_equals(
        exp = ls_case-exp_severity
        act = ls_result-severity
        msg = |exposure={ ls_case-exposure } severidade errada| ).
      cl_abap_unit_assert=>assert_equals(
        exp = ls_case-exp_code
        act = ls_result-reason_code
        msg = |exposure={ ls_case-exposure } código errado| ).
    ENDLOOP.
  ENDMETHOD.

ENDCLASS.
