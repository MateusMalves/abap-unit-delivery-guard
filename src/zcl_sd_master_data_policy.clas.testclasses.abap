*&---------------------------------------------------------------------*
*& Testes ABAP Unit — ZCL_SD_MASTER_DATA_POLICY
*&---------------------------------------------------------------------*
*& Cada bloqueio gravado no standard (KNA1-LOEVM, KNVV-LIFSD,
*& KNVV-AUFSD, VBAK-LIFSK) tem um teste próprio, e dois testes
*& provam a ORDEM de prioridade quando vários bloqueios coexistem:
*& o veredito desta policy é o primeiro bloqueio da fila
*& (cadastro eliminado > área de vendas > pedido).
*&
*& Em Python seria o mesmo: um teste por branch + teste de
*& precedência quando duas condições verdadeiras competem.
*&---------------------------------------------------------------------*
CLASS ltcl_master_data_policy DEFINITION FINAL
  FOR TESTING
  DURATION SHORT
  RISK LEVEL HARMLESS.

  PRIVATE SECTION.
    DATA mo_cut TYPE REF TO zcl_sd_master_data_policy.

    METHODS setup.

    CLASS-METHODS valid_context
      RETURNING
        VALUE(rs_context) TYPE zif_sd_delivery_policy=>ty_context.

    METHODS evaluate
      IMPORTING
        is_context       TYPE zif_sd_delivery_policy=>ty_context
      RETURNING
        VALUE(rs_result) TYPE zif_sd_delivery_policy=>ty_result.

    METHODS clean_customer_approved FOR TESTING.
    METHODS deleted_customer_blocks FOR TESTING.
    METHODS sales_area_delivery_block FOR TESTING.
    METHODS sales_area_order_block FOR TESTING.
    METHODS existing_delivery_block FOR TESTING.
    METHODS deleted_wins_over_all FOR TESTING.
    METHODS sales_area_wins_over_order FOR TESTING.

ENDCLASS.


CLASS ltcl_master_data_policy IMPLEMENTATION.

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

  METHOD clean_customer_approved.
    DATA(ls_result) = evaluate( valid_context( ) ).

    cl_abap_unit_assert=>assert_equals(
      exp = zif_sd_delivery_policy=>c_ok
      act = ls_result-severity ).
    cl_abap_unit_assert=>assert_equals(
      exp = 'MASTER_DATA'
      act = ls_result-policy ).
    cl_abap_unit_assert=>assert_false( ls_result-blocked ).
  ENDMETHOD.

  METHOD deleted_customer_blocks.
    DATA(ls_context) = valid_context( ).
    ls_context-customer_deleted = abap_true.  " KNA1-LOEVM

    DATA(ls_result) = evaluate( ls_context ).

    cl_abap_unit_assert=>assert_equals(
      exp = zif_sd_delivery_policy=>c_block
      act = ls_result-severity ).
    cl_abap_unit_assert=>assert_equals(
      exp = 'CUSTOMER_DELETED'
      act = ls_result-reason_code ).
    cl_abap_unit_assert=>assert_true( ls_result-blocked ).
  ENDMETHOD.

  METHOD sales_area_delivery_block.
    DATA(ls_context) = valid_context( ).
    ls_context-sales_area_block = '01'.  " KNVV-LIFSD

    DATA(ls_result) = evaluate( ls_context ).

    cl_abap_unit_assert=>assert_equals(
      exp = 'SALES_AREA_DELIVERY_BLOCK'
      act = ls_result-reason_code ).
    " A mensagem carrega o código gravado: quem lê o relatório
    " precisa saber QUAL bloqueio é, não só que existe um.
    cl_abap_unit_assert=>assert_true(
      act = xsdbool( ls_result-message CS '01' )
      msg = 'Mensagem deveria citar o código KNVV-LIFSD' ).
  ENDMETHOD.

  METHOD sales_area_order_block.
    DATA(ls_context) = valid_context( ).
    ls_context-order_block = '02'.  " KNVV-AUFSD

    DATA(ls_result) = evaluate( ls_context ).

    cl_abap_unit_assert=>assert_equals(
      exp = 'SALES_AREA_ORDER_BLOCK'
      act = ls_result-reason_code ).
    cl_abap_unit_assert=>assert_true( ls_result-blocked ).
  ENDMETHOD.

  METHOD existing_delivery_block.
    DATA(ls_context) = valid_context( ).
    ls_context-lifsk = '01'.  " VBAK-LIFSK já gravado no pedido

    DATA(ls_result) = evaluate( ls_context ).

    cl_abap_unit_assert=>assert_equals(
      exp = 'EXISTING_DELIVERY_BLOCK'
      act = ls_result-reason_code ).
    cl_abap_unit_assert=>assert_true( ls_result-blocked ).
  ENDMETHOD.

  METHOD deleted_wins_over_all.
    " Todos os bloqueios ao mesmo tempo: o veredito é o fato mais
    " grave (cadastro eliminado). As outras policies do guard
    " continuam rodando; aqui dentro, um veredito só.
    DATA(ls_context) = valid_context( ).
    ls_context-customer_deleted = abap_true.
    ls_context-sales_area_block = '01'.
    ls_context-order_block = '02'.
    ls_context-lifsk = '01'.

    DATA(ls_result) = evaluate( ls_context ).

    cl_abap_unit_assert=>assert_equals(
      exp = 'CUSTOMER_DELETED'
      act = ls_result-reason_code
      msg = 'Cadastro eliminado tem prioridade sobre os demais' ).
  ENDMETHOD.

  METHOD sales_area_wins_over_order.
    DATA(ls_context) = valid_context( ).
    ls_context-sales_area_block = '01'.
    ls_context-order_block = '02'.
    ls_context-lifsk = '01'.

    DATA(ls_result) = evaluate( ls_context ).

    cl_abap_unit_assert=>assert_equals(
      exp = 'SALES_AREA_DELIVERY_BLOCK'
      act = ls_result-reason_code
      msg = 'Bloqueio da área de vendas vem antes do do pedido' ).
  ENDMETHOD.

ENDCLASS.
