*&---------------------------------------------------------------------*
*& Testes ABAP Unit — ZCL_SD_COMPLETENESS_POLICY
*&---------------------------------------------------------------------*
*& Regra de completude: sem item bloqueia, tudo rejeitado
*& bloqueia, valor zero com item válido só alerta. Os testes
*& cobrem cada branch e as duas precedências (sem item e tudo
*& rejeitado vencem o alerta de valor zero).
*&
*& Nota de fronteira: rejeitados = total - 1 aprova; rejeitados
*& = total bloqueia. É o par de fronteira desta policy.
*&---------------------------------------------------------------------*
CLASS ltcl_completeness_policy DEFINITION FINAL
  FOR TESTING
  DURATION SHORT
  RISK LEVEL HARMLESS.

  PRIVATE SECTION.
    DATA mo_cut TYPE REF TO zcl_sd_completeness_policy.

    METHODS setup.

    CLASS-METHODS valid_context
      RETURNING
        VALUE(rs_context) TYPE zif_sd_delivery_policy=>ty_context.

    METHODS evaluate
      IMPORTING
        is_context       TYPE zif_sd_delivery_policy=>ty_context
      RETURNING
        VALUE(rs_result) TYPE zif_sd_delivery_policy=>ty_result.

    METHODS complete_order_approved FOR TESTING.
    METHODS no_items_blocks FOR TESTING.
    METHODS all_items_rejected_blocks FOR TESTING.
    METHODS one_item_left_approved FOR TESTING.
    METHODS zero_value_warns FOR TESTING.
    METHODS no_items_wins_over_zero FOR TESTING.
    METHODS all_rejected_wins_over_zero FOR TESTING.

ENDCLASS.


CLASS ltcl_completeness_policy IMPLEMENTATION.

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

  METHOD complete_order_approved.
    DATA(ls_result) = evaluate( valid_context( ) ).

    cl_abap_unit_assert=>assert_equals(
      exp = zif_sd_delivery_policy=>c_ok
      act = ls_result-severity ).
    cl_abap_unit_assert=>assert_equals(
      exp = 'COMPLETENESS'
      act = ls_result-policy ).
  ENDMETHOD.

  METHOD no_items_blocks.
    DATA(ls_context) = valid_context( ).
    ls_context-item_count = 0.
    ls_context-rejected_count = 0.

    DATA(ls_result) = evaluate( ls_context ).

    cl_abap_unit_assert=>assert_equals(
      exp = zif_sd_delivery_policy=>c_block
      act = ls_result-severity ).
    cl_abap_unit_assert=>assert_equals(
      exp = 'NO_ITEMS'
      act = ls_result-reason_code ).
    cl_abap_unit_assert=>assert_true( ls_result-blocked ).
  ENDMETHOD.

  METHOD all_items_rejected_blocks.
    DATA(ls_context) = valid_context( ).
    ls_context-item_count = 3.
    ls_context-rejected_count = 3.  " VBAP-ABGRU em todos

    DATA(ls_result) = evaluate( ls_context ).

    cl_abap_unit_assert=>assert_equals(
      exp = 'ALL_ITEMS_REJECTED'
      act = ls_result-reason_code ).
    cl_abap_unit_assert=>assert_true( ls_result-blocked ).
  ENDMETHOD.

  METHOD one_item_left_approved.
    " Fronteira: sobra 1 item válido de 3 — entrega o que sobrou,
    " a policy não bloqueia por rejeição parcial.
    DATA(ls_context) = valid_context( ).
    ls_context-item_count = 3.
    ls_context-rejected_count = 2.

    DATA(ls_result) = evaluate( ls_context ).

    cl_abap_unit_assert=>assert_equals(
      exp = zif_sd_delivery_policy=>c_ok
      act = ls_result-severity
      msg = 'Rejeição parcial não bloqueia' ).
  ENDMETHOD.

  METHOD zero_value_warns.
    " Valor zero com item válido pode ser bonificação/amostra:
    " alerta para olho humano, não bloqueio.
    DATA(ls_context) = valid_context( ).
    ls_context-netwr = '0.00'.

    DATA(ls_result) = evaluate( ls_context ).

    cl_abap_unit_assert=>assert_equals(
      exp = zif_sd_delivery_policy=>c_warning
      act = ls_result-severity ).
    cl_abap_unit_assert=>assert_equals(
      exp = 'ZERO_VALUE'
      act = ls_result-reason_code ).
    cl_abap_unit_assert=>assert_false( ls_result-blocked ).
  ENDMETHOD.

  METHOD no_items_wins_over_zero.
    DATA(ls_context) = valid_context( ).
    ls_context-item_count = 0.
    ls_context-rejected_count = 0.
    ls_context-netwr = '0.00'.

    DATA(ls_result) = evaluate( ls_context ).

    cl_abap_unit_assert=>assert_equals(
      exp = 'NO_ITEMS'
      act = ls_result-reason_code
      msg = 'Sem item é bloqueio, não alerta de valor zero' ).
  ENDMETHOD.

  METHOD all_rejected_wins_over_zero.
    DATA(ls_context) = valid_context( ).
    ls_context-item_count = 2.
    ls_context-rejected_count = 2.
    ls_context-netwr = '0.00'.

    DATA(ls_result) = evaluate( ls_context ).

    cl_abap_unit_assert=>assert_equals(
      exp = 'ALL_ITEMS_REJECTED'
      act = ls_result-reason_code ).
  ENDMETHOD.

ENDCLASS.
