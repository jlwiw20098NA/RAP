"! Application Job: 자재 E 플랜트 확장
"! - 업무 로직 없음. 파라미터를 받아 ZCL_MRMD_PLANT_EXT=>EXTEND_E_PLANTS를 호출하고 결과를 애플리케이션 로그에 기록
"! - 온프레미스 현재 방식: IF_APJ_DT_EXEC_OBJECT(파라미터 정의) + IF_APJ_RT_EXEC_OBJECT(실행)
"!   IF_APJ_RT_RUN을 쓸 수 있는 시스템이면 README의 대안 코드 참고
"!
"! TODO: 애플리케이션 로그 오브젝트/서브오브젝트(ZMRMD_LOG / PLANT_EXT)를 먼저 만들어야 함
"!   ADT: New → Other ABAP Repository Object → Application Log Object
CLASS zcl_mrmd_plant_ext_job DEFINITION
  PUBLIC FINAL CREATE PUBLIC.

  PUBLIC SECTION.
    INTERFACES if_apj_dt_exec_object.
    INTERFACES if_apj_rt_exec_object.

  PRIVATE SECTION.
    CONSTANTS: gc_log_object    TYPE c LENGTH 20 VALUE 'ZMRMD_LOG',   " TODO
               gc_log_subobject TYPE c LENGTH 20 VALUE 'PLANT_EXT'.   " TODO
ENDCLASS.


CLASS zcl_mrmd_plant_ext_job IMPLEMENTATION.

  METHOD if_apj_dt_exec_object~get_parameters.
    " 잡 선택 화면 파라미터
    et_parameter_def = VALUE #(
      ( selname = 'S_MATNR' kind = if_apj_dt_exec_object=>select_option
        datatype = 'C' length = 40 param_text = '자재'
        changeable_ind = abap_true )
      ( selname = 'S_WERKS' kind = if_apj_dt_exec_object=>select_option
        datatype = 'C' length = 4  param_text = '대상 E 플랜트'
        changeable_ind = abap_true mandatory_ind = abap_true )
      ( selname = 'P_REFWK' kind = if_apj_dt_exec_object=>parameter
        datatype = 'C' length = 4  param_text = '참조 플랜트'
        changeable_ind = abap_true )
      ( selname = 'P_TEST'  kind = if_apj_dt_exec_object=>parameter
        datatype = 'C' length = 1  param_text = '테스트 실행'
        checkbox_ind = abap_true changeable_ind = abap_true ) ).

    " 기본값: E로 시작하는 플랜트, 테스트 실행 켜짐
    et_parameter_val = VALUE #(
      ( selname = 'S_WERKS' kind = if_apj_dt_exec_object=>select_option
        sign = 'I' option = 'CP' low = 'E*' )
      ( selname = 'P_TEST'  kind = if_apj_dt_exec_object=>parameter
        sign = 'I' option = 'EQ' low = abap_true ) ).
  ENDMETHOD.


  METHOD if_apj_rt_exec_object~execute.
    DATA lt_matnr     TYPE zcl_mrmd_plant_ext=>tt_matnr_range.
    DATA lt_plant     TYPE zcl_mrmd_plant_ext=>tt_plant_range.
    DATA lv_ref_plant TYPE werks_d.
    DATA lv_test      TYPE abap_bool.

    " 1. 파라미터 받기
    LOOP AT it_parameters INTO DATA(ls_par).
      CASE ls_par-selname.
        WHEN 'S_MATNR'.
          APPEND VALUE #( sign = ls_par-sign option = ls_par-option
                          low  = ls_par-low  high   = ls_par-high ) TO lt_matnr.
        WHEN 'S_WERKS'.
          APPEND VALUE #( sign = ls_par-sign option = ls_par-option
                          low  = ls_par-low  high   = ls_par-high ) TO lt_plant.
        WHEN 'P_REFWK'.
          lv_ref_plant = ls_par-low.
        WHEN 'P_TEST'.
          lv_test = xsdbool( ls_par-low = abap_true ).
      ENDCASE.
    ENDLOOP.

    " 2. 공통 로직 호출 (화면 리포트와 같은 메서드)
    DATA(lt_result) = zcl_mrmd_plant_ext=>extend_e_plants(
                        it_matnr     = lt_matnr
                        it_plant     = lt_plant
                        iv_ref_plant = lv_ref_plant
                        iv_test      = lv_test ).

    " 3. 애플리케이션 로그 (Application Jobs 앱의 잡 로그에서 확인)
    TRY.
        DATA(lo_log) = cl_bali_log=>create_with_header(
                         cl_bali_header_setter=>create( object    = gc_log_object
                                                        subobject = gc_log_subobject ) ).

        DATA(lv_ok)  = REDUCE i( INIT n = 0 FOR r IN lt_result WHERE ( status = zcl_mrmd_plant_ext=>gc_status-success ) NEXT n = n + 1 ).
        DATA(lv_err) = REDUCE i( INIT n = 0 FOR r IN lt_result WHERE ( status = zcl_mrmd_plant_ext=>gc_status-error )   NEXT n = n + 1 ).
        lo_log->add_item( cl_bali_free_text_setter=>create(
                            severity = if_bali_constants=>c_severity_status
                            text     = |완료 { lv_ok }건, 오류 { lv_err }건{ COND #( WHEN lv_test = abap_true THEN ' (테스트)' ) }| ) ).

        LOOP AT lt_result INTO DATA(ls_res).
          DATA(lv_text) = |{ ls_res-product } / { ls_res-plant }: { ls_res-message }|.
          lo_log->add_item( cl_bali_free_text_setter=>create(
                              severity = SWITCH #( ls_res-status
                                                   WHEN zcl_mrmd_plant_ext=>gc_status-error   THEN if_bali_constants=>c_severity_error
                                                   WHEN zcl_mrmd_plant_ext=>gc_status-success THEN if_bali_constants=>c_severity_status
                                                   ELSE if_bali_constants=>c_severity_information )
                              text     = CONV #( substring( val = lv_text
                                                            len = nmin( val1 = strlen( lv_text ) val2 = 200 ) ) ) ) ).   " 자유 텍스트는 200자 제한
        ENDLOOP.

        cl_bali_log_db=>get_instance( )->save_log( log                        = lo_log
                                                   assign_to_current_appl_job = abap_true ).
      CATCH cx_bali_runtime.
        " 로그 저장 실패는 플랜트 확장 결과에 영향 주지 않음 (확장은 이미 자재 단위로 커밋됨)
        " 로그 오브젝트가 없으면 여기로 옴 → TODO의 로그 오브젝트 생성 확인
    ENDTRY.
  ENDMETHOD.

ENDCLASS.
