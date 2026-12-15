*&---------------------------------------------------------------------*
*& Report ZMRMD_R_PLANT_EXT
*&---------------------------------------------------------------------*
*& 자재 E 플랜트 확장 - Web GUI 화면
*& - 업무 로직 없음. ZCL_MRMD_PLANT_EXT=>EXTEND_E_PLANTS 호출 후 결과를 ALV로 표시
*& - Application Job(ZCL_MRMD_PLANT_EXT_JOB)과 같은 메서드를 사용
*&---------------------------------------------------------------------*
REPORT zmrmd_r_plant_ext.

DATA gv_matnr TYPE matnr.
DATA gv_werks TYPE werks_d.

SELECTION-SCREEN BEGIN OF BLOCK b1 WITH FRAME TITLE TEXT-b01.
  SELECT-OPTIONS s_matnr FOR gv_matnr.
  SELECT-OPTIONS s_werks FOR gv_werks OBLIGATORY DEFAULT 'E*' OPTION CP.
  PARAMETERS     p_refwk TYPE werks_d.
SELECTION-SCREEN END OF BLOCK b1.

SELECTION-SCREEN BEGIN OF BLOCK b2 WITH FRAME TITLE TEXT-b02.
  PARAMETERS p_test  AS CHECKBOX DEFAULT 'X'.
  PARAMETERS p_exist AS CHECKBOX.
SELECTION-SCREEN END OF BLOCK b2.

START-OF-SELECTION.
  " 범위 타입 변환 (select-options → 클래스 범위 타입)
  DATA(lt_matnr) = CORRESPONDING zcl_mrmd_plant_ext=>tt_matnr_range( s_matnr[] ).
  DATA(lt_plant) = CORRESPONDING zcl_mrmd_plant_ext=>tt_plant_range( s_werks[] ).

  DATA(gt_result) = zcl_mrmd_plant_ext=>extend_e_plants(
                      it_matnr      = lt_matnr
                      it_plant      = lt_plant
                      iv_ref_plant  = p_refwk
                      iv_test       = xsdbool( p_test = abap_true )
                      iv_show_exist = xsdbool( p_exist = abap_true ) ).

  IF gt_result IS INITIAL.
    MESSAGE '확장할 대상이 없습니다' TYPE 'S'.
    RETURN.
  ENDIF.

  TRY.
      cl_salv_table=>factory( IMPORTING r_salv_table = DATA(go_alv)
                              CHANGING  t_table      = gt_result ).
      go_alv->get_functions( )->set_all( abap_true ).
      go_alv->get_columns( )->set_optimize( abap_true ).
      go_alv->get_columns( )->get_column( 'PRODUCT' )->set_medium_text( '자재' ).
      go_alv->get_columns( )->get_column( 'PLANT' )->set_medium_text( '플랜트' ).
      go_alv->get_columns( )->get_column( 'STATUS' )->set_medium_text( '상태' ).
      go_alv->get_columns( )->get_column( 'MESSAGE' )->set_medium_text( '메시지' ).
      go_alv->display( ).
    CATCH cx_salv_msg cx_salv_not_found.
      MESSAGE 'ALV 표시 오류' TYPE 'E'.
  ENDTRY.

*  텍스트 요소 (Goto → Text Elements)
*  TEXT-B01: 조회 조건
*  TEXT-B02: 실행 옵션
*  선택 텍스트: S_MATNR 자재 / S_WERKS 대상 E 플랜트 / P_REFWK 참조 플랜트
*              P_TEST 테스트 실행 / P_EXIST 기존 확장도 표시
