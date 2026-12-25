*&---------------------------------------------------------------------*
*& Testes ABAP Unit — ZCL_SD_ORDER_GUARD
*&---------------------------------------------------------------------*
*& O guard é testado de dois jeitos, de propósito:
*&
*& 1. ISOLADO, com fake policy (lcl_fake_policy): o guard depende
*&    da interface ZIF_SD_DELIVERY_POLICY, então o teste injeta
*&    policies falsas com severidade controlada e prova só a
*&    agregação — pior severidade vence, todas rodam mesmo após
*&    bloqueio, resumo só com motivo sinalizado. É o test double
*&    do pytest (stub/fake), sem framework de mock: a interface
*&    pequena torna o fake trivial de escrever à mão.
*&
*& 2. COMPOSTO, com as três policies reais (create_default):
*&    prova a fiação completa contexto -> decisão, ainda sem
*&    banco, porque policy nenhuma lê tabela standard.
*&
*& E a validação de contexto: cada entrada impossível sobe
*& ZCX_SD_ORDER_INVALID com o detalhe certo (TRY/CATCH +
*& assert no mv_detail; se não subir, fail() derruba o teste).
*&---------------------------------------------------------------------*

" Fake policy: devolve sempre o veredito configurado e conta
" quantas vezes foi chamada (para provar que o guard não para
" no primeiro bloqueio).
CLASS lcl_fake_policy DEFINITION FINAL CREATE PUBLIC.

  PUBLIC SECTION.
    INTERFACES zif_sd_delivery_policy.

    DATA mv_calls TYPE i READ-ONLY.

    METHODS constructor
      IMPORTING
        iv_name     TYPE string
        iv_severity TYPE i.

  PRIVATE SECTION.
    DATA mv_name TYPE string.
    DATA mv_severity TYPE i.

ENDCLASS.


CLASS lcl_fake_policy IMPLEMENTATION.

  METHOD constructor.
    mv_name = iv_name.
    mv_severity = iv_severity.
  ENDMETHOD.

  METHOD zif_sd_delivery_policy~evaluate.
    mv_calls = mv_calls + 1.
    rs_result = VALUE #(
      policy      = mv_name
      severity    = mv_severity
      blocked     = xsdbool(
                      mv_severity = zif_sd_delivery_policy=>c_block )
      reason_code = COND #( WHEN mv_severity =
                               zif_sd_delivery_policy=>c_ok
                            THEN 'OK'
                            ELSE |{ mv_name }_FLAGGED| )
      message     = |fake { mv_name }| ).
  ENDMETHOD.

ENDCLASS.


CLASS ltcl_order_guard DEFINITION FINAL
  FOR TESTING
  DURATION SHORT
  RISK LEVEL HARMLESS.

  PRIVATE SECTION.
    CLASS-METHODS valid_context
      RETURNING
        VALUE(rs_context) TYPE zif_sd_delivery_policy=>ty_context.

    " Monta guard só com fakes, nas severidades pedidas.
    CLASS-METHODS guard_with
      IMPORTING
        it_policies      TYPE zcl_sd_order_guard=>ty_policies
      RETURNING
        VALUE(ro_guard)  TYPE REF TO zcl_sd_order_guard.

    METHODS all_ok_releases FOR TESTING.
    METHODS warning_only_does_not_block FOR TESTING.
    METHODS worst_severity_wins FOR TESTING.
    METHODS block_first_still_blocks FOR TESTING.
    METHODS all_policies_always_run FOR TESTING.
    METHODS reasons_skip_ok_policies FOR TESTING.
    METHODS decision_carries_keys FOR TESTING.
    METHODS empty_policy_list_uses_default FOR TESTING.
    METHODS default_guard_releases_clean FOR TESTING.
    METHODS default_guard_blocks_dirty FOR TESTING.
    METHODS empty_vbeln_raises FOR TESTING.
    METHODS empty_kunnr_raises FOR TESTING.
    METHODS empty_currency_raises FOR TESTING.
    METHODS negative_value_raises FOR TESTING.
    METHODS negative_count_raises FOR TESTING.
    METHODS rejected_over_total_raises FOR TESTING.

ENDCLASS.


CLASS ltcl_order_guard IMPLEMENTATION.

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

  METHOD guard_with.
    ro_guard = NEW #( it_policies = it_policies ).
  ENDMETHOD.

  METHOD all_ok_releases.
    DATA(lo_guard) = guard_with( VALUE #(
      ( NEW lcl_fake_policy(
          iv_name = 'FAKE_A'
          iv_severity = zif_sd_delivery_policy=>c_ok ) )
      ( NEW lcl_fake_policy(
          iv_name = 'FAKE_B'
          iv_severity = zif_sd_delivery_policy=>c_ok ) ) ) ).

    DATA(ls_decision) = lo_guard->evaluate( valid_context( ) ).

    cl_abap_unit_assert=>assert_equals(
      exp = zif_sd_delivery_policy=>c_ok
      act = ls_decision-severity ).
    cl_abap_unit_assert=>assert_false( ls_decision-blocked ).
    cl_abap_unit_assert=>assert_equals(
      exp = 2
      act = lines( ls_decision-results )
      msg = 'Um veredito por policy, mesmo aprovado' ).
    cl_abap_unit_assert=>assert_true(
      act = xsdbool( ls_decision-reasons CS 'Liberado' )
      msg = 'Resumo de pedido liberado precisa dizer isso' ).
  ENDMETHOD.

  METHOD warning_only_does_not_block.
    DATA(lo_guard) = guard_with( VALUE #(
      ( NEW lcl_fake_policy(
          iv_name = 'FAKE_WARN'
          iv_severity = zif_sd_delivery_policy=>c_warning ) ) ) ).

    DATA(ls_decision) = lo_guard->evaluate( valid_context( ) ).

    cl_abap_unit_assert=>assert_equals(
      exp = zif_sd_delivery_policy=>c_warning
      act = ls_decision-severity ).
    cl_abap_unit_assert=>assert_false(
      act = ls_decision-blocked
      msg = 'Alerta sozinho não bloqueia a entrega' ).
  ENDMETHOD.

  METHOD worst_severity_wins.
    DATA(lo_guard) = guard_with( VALUE #(
      ( NEW lcl_fake_policy(
          iv_name = 'FAKE_OK'
          iv_severity = zif_sd_delivery_policy=>c_ok ) )
      ( NEW lcl_fake_policy(
          iv_name = 'FAKE_WARN'
          iv_severity = zif_sd_delivery_policy=>c_warning ) )
      ( NEW lcl_fake_policy(
          iv_name = 'FAKE_BLOCK'
          iv_severity = zif_sd_delivery_policy=>c_block ) ) ) ).

    DATA(ls_decision) = lo_guard->evaluate( valid_context( ) ).

    cl_abap_unit_assert=>assert_equals(
      exp = zif_sd_delivery_policy=>c_block
      act = ls_decision-severity ).
    cl_abap_unit_assert=>assert_true( ls_decision-blocked ).
  ENDMETHOD.

  METHOD block_first_still_blocks.
    " Ordem invertida: bloqueio primeiro, alerta depois. A pior
    " severidade não pode ser rebaixada pelo que vem depois.
    DATA(lo_guard) = guard_with( VALUE #(
      ( NEW lcl_fake_policy(
          iv_name = 'FAKE_BLOCK'
          iv_severity = zif_sd_delivery_policy=>c_block ) )
      ( NEW lcl_fake_policy(
          iv_name = 'FAKE_WARN'
          iv_severity = zif_sd_delivery_policy=>c_warning ) ) ) ).

    DATA(ls_decision) = lo_guard->evaluate( valid_context( ) ).

    cl_abap_unit_assert=>assert_equals(
      exp = zif_sd_delivery_policy=>c_block
      act = ls_decision-severity ).
    cl_abap_unit_assert=>assert_true( ls_decision-blocked ).
  ENDMETHOD.

  METHOD all_policies_always_run.
    " Diagnóstico completo, não fail-fast: mesmo com a primeira
    " policy bloqueando, as seguintes rodam — o usuário corrige
    " tudo de uma vez em vez de descobrir um motivo por rodada.
    DATA(lo_first) = NEW lcl_fake_policy(
      iv_name = 'FAKE_BLOCK'
      iv_severity = zif_sd_delivery_policy=>c_block ).
    DATA(lo_second) = NEW lcl_fake_policy(
      iv_name = 'FAKE_WARN'
      iv_severity = zif_sd_delivery_policy=>c_warning ).
    DATA(lo_third) = NEW lcl_fake_policy(
      iv_name = 'FAKE_OK'
      iv_severity = zif_sd_delivery_policy=>c_ok ).
    DATA(lo_guard) = guard_with( VALUE #(
      ( lo_first ) ( lo_second ) ( lo_third ) ) ).

    DATA(ls_decision) = lo_guard->evaluate( valid_context( ) ).

    cl_abap_unit_assert=>assert_equals(
      exp = 1
      act = lo_first->mv_calls ).
    cl_abap_unit_assert=>assert_equals(
      exp = 1
      act = lo_second->mv_calls
      msg = 'Policy após bloqueio também precisa rodar' ).
    cl_abap_unit_assert=>assert_equals(
      exp = 1
      act = lo_third->mv_calls ).
    cl_abap_unit_assert=>assert_equals(
      exp = 3
      act = lines( ls_decision-results ) ).
  ENDMETHOD.

  METHOD reasons_skip_ok_policies.
    DATA(lo_guard) = guard_with( VALUE #(
      ( NEW lcl_fake_policy(
          iv_name = 'FAKE_OK'
          iv_severity = zif_sd_delivery_policy=>c_ok ) )
      ( NEW lcl_fake_policy(
          iv_name = 'FAKE_WARN'
          iv_severity = zif_sd_delivery_policy=>c_warning ) ) ) ).

    DATA(ls_decision) = lo_guard->evaluate( valid_context( ) ).

    cl_abap_unit_assert=>assert_true(
      act = xsdbool( ls_decision-reasons CS 'FAKE_WARN' )
      msg = 'Resumo precisa citar a policy que sinalizou' ).
    cl_abap_unit_assert=>assert_false(
      act = xsdbool( ls_decision-reasons CS 'FAKE_OK' )
      msg = 'Policy aprovada não polui o resumo' ).
  ENDMETHOD.

  METHOD decision_carries_keys.
    DATA(lo_guard) = zcl_sd_order_guard=>create_default( ).

    DATA(ls_decision) = lo_guard->evaluate( valid_context( ) ).

    cl_abap_unit_assert=>assert_equals(
      exp = '0000001000'
      act = ls_decision-vbeln ).
    cl_abap_unit_assert=>assert_equals(
      exp = '0000002000'
      act = ls_decision-kunnr ).
  ENDMETHOD.

  METHOD empty_policy_list_uses_default.
    " Lista vazia não significa "sem regra nenhuma": cai no
    " conjunto default. Cliente eliminado continua bloqueando.
    DATA(lo_guard) = NEW zcl_sd_order_guard(
      it_policies = VALUE #( ) ).
    DATA(ls_context) = valid_context( ).
    ls_context-customer_deleted = abap_true.

    DATA(ls_decision) = lo_guard->evaluate( ls_context ).

    cl_abap_unit_assert=>assert_true(
      act = ls_decision-blocked
      msg = 'Lista vazia deveria usar as policies default' ).
    cl_abap_unit_assert=>assert_equals(
      exp = 3
      act = lines( ls_decision-results ) ).
  ENDMETHOD.

  METHOD default_guard_releases_clean.
    DATA(lo_guard) = zcl_sd_order_guard=>create_default( ).

    DATA(ls_decision) = lo_guard->evaluate( valid_context( ) ).

    cl_abap_unit_assert=>assert_false( ls_decision-blocked ).
    cl_abap_unit_assert=>assert_equals(
      exp = 3
      act = lines( ls_decision-results )
      msg = 'Default = crédito + cadastro + completude' ).
  ENDMETHOD.

  METHOD default_guard_blocks_dirty.
    " Três problemas ao mesmo tempo, um por policy: crédito
    " estourado, cliente eliminado e pedido sem itens. A decisão
    " bloqueia e o resumo cita os três motivos de uma vez.
    DATA(lo_guard) = zcl_sd_order_guard=>create_default( ).
    DATA(ls_context) = valid_context( ).
    ls_context-credit_exposure = '2000.00'.
    ls_context-customer_deleted = abap_true.
    ls_context-item_count = 0.
    ls_context-rejected_count = 0.

    DATA(ls_decision) = lo_guard->evaluate( ls_context ).

    cl_abap_unit_assert=>assert_true( ls_decision-blocked ).
    cl_abap_unit_assert=>assert_true(
      act = xsdbool( ls_decision-reasons CS 'CREDIT' ) ).
    cl_abap_unit_assert=>assert_true(
      act = xsdbool( ls_decision-reasons CS 'MASTER_DATA' ) ).
    cl_abap_unit_assert=>assert_true(
      act = xsdbool( ls_decision-reasons CS 'COMPLETENESS' ) ).
  ENDMETHOD.

  METHOD empty_vbeln_raises.
    DATA(ls_context) = valid_context( ).
    CLEAR ls_context-vbeln.
    DATA(lo_guard) = zcl_sd_order_guard=>create_default( ).

    TRY.
        DATA(ls_decision) = lo_guard->evaluate( ls_context ).
        cl_abap_unit_assert=>fail(
          'VBELN vazio deveria subir ZCX_SD_ORDER_INVALID' ).
      CATCH zcx_sd_order_invalid INTO DATA(lo_ex).
        cl_abap_unit_assert=>assert_equals(
          exp = 'VBELN vazio'
          act = lo_ex->mv_detail ).
    ENDTRY.
  ENDMETHOD.

  METHOD empty_kunnr_raises.
    DATA(ls_context) = valid_context( ).
    CLEAR ls_context-kunnr.
    DATA(lo_guard) = zcl_sd_order_guard=>create_default( ).

    TRY.
        DATA(ls_decision) = lo_guard->evaluate( ls_context ).
        cl_abap_unit_assert=>fail(
          'KUNNR vazio deveria subir ZCX_SD_ORDER_INVALID' ).
      CATCH zcx_sd_order_invalid INTO DATA(lo_ex).
        cl_abap_unit_assert=>assert_equals(
          exp = 'KUNNR vazio'
          act = lo_ex->mv_detail ).
    ENDTRY.
  ENDMETHOD.

  METHOD empty_currency_raises.
    DATA(ls_context) = valid_context( ).
    CLEAR ls_context-waerk.
    DATA(lo_guard) = zcl_sd_order_guard=>create_default( ).

    TRY.
        DATA(ls_decision) = lo_guard->evaluate( ls_context ).
        cl_abap_unit_assert=>fail(
          'Moeda vazia deveria subir ZCX_SD_ORDER_INVALID' ).
      CATCH zcx_sd_order_invalid INTO DATA(lo_ex).
        cl_abap_unit_assert=>assert_equals(
          exp = 'WAERK (moeda) vazia'
          act = lo_ex->mv_detail ).
    ENDTRY.
  ENDMETHOD.

  METHOD negative_value_raises.
    DATA(ls_context) = valid_context( ).
    ls_context-netwr = '-1.00'.
    DATA(lo_guard) = zcl_sd_order_guard=>create_default( ).

    TRY.
        DATA(ls_decision) = lo_guard->evaluate( ls_context ).
        cl_abap_unit_assert=>fail(
          'NETWR negativo deveria subir ZCX_SD_ORDER_INVALID' ).
      CATCH zcx_sd_order_invalid INTO DATA(lo_ex).
        cl_abap_unit_assert=>assert_equals(
          exp = 'NETWR negativo'
          act = lo_ex->mv_detail ).
    ENDTRY.
  ENDMETHOD.

  METHOD negative_count_raises.
    DATA(ls_context) = valid_context( ).
    ls_context-item_count = -1.
    DATA(lo_guard) = zcl_sd_order_guard=>create_default( ).

    TRY.
        DATA(ls_decision) = lo_guard->evaluate( ls_context ).
        cl_abap_unit_assert=>fail(
          'Contagem negativa deveria subir ZCX_SD_ORDER_INVALID' ).
      CATCH zcx_sd_order_invalid INTO DATA(lo_ex).
        cl_abap_unit_assert=>assert_equals(
          exp = 'Contagem de itens negativa'
          act = lo_ex->mv_detail ).
    ENDTRY.
  ENDMETHOD.

  METHOD rejected_over_total_raises.
    " Rejeitados > total é contexto impossível (defeito de quem
    " montou), não regra de negócio: exceção, não bloqueio.
    DATA(ls_context) = valid_context( ).
    ls_context-item_count = 2.
    ls_context-rejected_count = 3.
    DATA(lo_guard) = zcl_sd_order_guard=>create_default( ).

    TRY.
        DATA(ls_decision) = lo_guard->evaluate( ls_context ).
        cl_abap_unit_assert=>fail(
          'Rejeitados > total deveria subir ZCX_SD_ORDER_INVALID' ).
      CATCH zcx_sd_order_invalid INTO DATA(lo_ex).
        cl_abap_unit_assert=>assert_equals(
          exp = 'Itens rejeitados maior que total de itens'
          act = lo_ex->mv_detail ).
    ENDTRY.
  ENDMETHOD.

ENDCLASS.
