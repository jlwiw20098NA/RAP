"! 자재의 E 플랜트 확장 (공통 로직)
"! - 대상 자재 중 지정한 E 플랜트가 없는 것만 플랜트를 생성
"! - Web GUI 리포트(ZMRMD_R_PLANT_EXT)와 Application Job(ZCL_MRMD_PLANT_EXT_JOB)이 모두 이 메서드만 호출
"!
"! [수정 #1] 2026-12-15 I_ProductTP_2(EML) → BAPI_MATERIAL_SAVEDATA (as-is와 동일)
"!   이유: 플랜트 저장 시 가용성 점검(MARC-MTVFP)이 필수인데,
"!         - ProductPlant 엔티티에는 AvailabilityCheckType이 없고
"!         - SupplyPlanning 엔티티는 새 플랜트와 같은 LUW에서 만들 수 없음 (dependency / key initial)
"!         - 플랜트를 먼저 커밋하면 MTVFP가 없어 저장 자체가 실패
"!   → I_ProductTP_2로는 한 LUW로 처리 불가. BAPI 한 번 호출로 플랜트 + MRP 유형 + 가용성 점검을 함께 저장
"!   커밋 단위: 자재 × 플랜트 (BAPI 한 번 = 한 LUW)
CLASS zcl_mrmd_plant_ext DEFINITION
  PUBLIC FINAL CREATE PUBLIC.

  PUBLIC SECTION.
    TYPES tt_matnr_range TYPE RANGE OF matnr.
    TYPES tt_plant_range TYPE RANGE OF werks_d.

    TYPES: BEGIN OF ty_result,
             product TYPE matnr,
             plant   TYPE werks_d,
             "! S = 생성 성공, E = 오류, T = 테스트(저장 안 함), I = 이미 있음(건너뜀)
             status  TYPE c LENGTH 1,
             message TYPE string,
           END OF ty_result,
           tt_result TYPE STANDARD TABLE OF ty_result WITH EMPTY KEY.

    CONSTANTS: BEGIN OF gc_status,
                 success TYPE c LENGTH 1 VALUE 'S',
                 error   TYPE c LENGTH 1 VALUE 'E',
                 test    TYPE c LENGTH 1 VALUE 'T',
                 exists  TYPE c LENGTH 1 VALUE 'I',
               END OF gc_status.

    "! @parameter it_matnr      | 대상 자재 범위
    "! @parameter it_plant      | 대상 E 플랜트 범위 (예: E* 또는 E001, E002)
    "! @parameter iv_test       | X = 테스트 실행 (BAPI 체크 후 롤백, 저장 안 함)
    "! @parameter iv_show_exist | X = 이미 있는 조합도 결과에 표시
    "! [수정 #1] iv_ref_plant 제거 (as-is는 참조 플랜트 복사 없음)
    CLASS-METHODS extend_e_plants
      IMPORTING it_matnr         TYPE tt_matnr_range
                it_plant         TYPE tt_plant_range
                iv_test          TYPE abap_bool DEFAULT abap_false
                iv_show_exist    TYPE abap_bool DEFAULT abap_false
      RETURNING VALUE(rt_result) TYPE tt_result.

  PRIVATE SECTION.
    TYPES: BEGIN OF ty_pair,
             product TYPE matnr,
             plant   TYPE werks_d,
           END OF ty_pair,
           tt_pair TYPE SORTED TABLE OF ty_pair WITH UNIQUE KEY product plant.

    TYPES tt_plant TYPE STANDARD TABLE OF werks_d WITH EMPTY KEY.

    "! 플랜트별 MRP 유형 / 가용성 점검 값
    TYPES: BEGIN OF ty_setting,
             mrp_type   TYPE dismm,
             availcheck TYPE mtvfp,
           END OF ty_setting.

    "! [수정 #1] as-is의 ls_set(mrp_type, availcheck)을 가져오는 자리
    CLASS-METHODS get_setting
      IMPORTING iv_matnr          TYPE matnr
                iv_plant          TYPE werks_d
      RETURNING VALUE(rs_setting) TYPE ty_setting.

    "! [수정 #1] BAPI 1회 호출 = 자재 1건 × 플랜트 1건
    CLASS-METHODS extend_one
      IMPORTING iv_matnr         TYPE matnr
                iv_plant         TYPE werks_d
                iv_test          TYPE abap_bool
      RETURNING VALUE(rs_result) TYPE ty_result.
ENDCLASS.


CLASS zcl_mrmd_plant_ext IMPLEMENTATION.

  METHOD extend_e_plants.

    "---------------------------------------------------------------
    " 1. 대상 E 플랜트 확정 (범위 → 실제 존재하는 플랜트 목록)
    "    범위가 CP(E*)여도 실제 플랜트 코드만 남음
    "---------------------------------------------------------------
    DATA lt_plant TYPE tt_plant.
    SELECT Plant FROM I_Plant
      WHERE Plant IN @it_plant
      ORDER BY Plant
      INTO TABLE @lt_plant.
    IF lt_plant IS INITIAL.
      APPEND VALUE #( status = gc_status-error message = |대상 플랜트가 없습니다| ) TO rt_result.
      RETURN.
    ENDIF.

    "---------------------------------------------------------------
    " 2. 대상 자재
    "---------------------------------------------------------------
    SELECT Product FROM I_Product
      WHERE Product IN @it_matnr
      ORDER BY Product
      INTO TABLE @DATA(lt_product).
      " TODO: as-is의 추가 조건(자재유형 등)이 있으면 여기
    IF lt_product IS INITIAL.
      APPEND VALUE #( status = gc_status-error message = |대상 자재가 없습니다| ) TO rt_result.
      RETURN.
    ENDIF.

    "---------------------------------------------------------------
    " 3. 이미 있는 (자재, 플랜트) 조합
    "---------------------------------------------------------------
    DATA lt_exist TYPE tt_pair.
    SELECT p~Product, p~Plant
      FROM I_ProductPlantBasic AS p
      INNER JOIN @lt_product AS m ON m~Product = p~Product
      WHERE p~Plant IN @it_plant
      INTO CORRESPONDING FIELDS OF TABLE @lt_exist
      WITH PRIVILEGED ACCESS.

    "---------------------------------------------------------------
    " 4. 자재 × 플랜트: 없는 조합만 BAPI로 생성
    "---------------------------------------------------------------
    LOOP AT lt_product INTO DATA(ls_prod).
      LOOP AT lt_plant INTO DATA(lv_plant).

        IF line_exists( lt_exist[ product = ls_prod-Product plant = lv_plant ] ).
          IF iv_show_exist = abap_true.
            APPEND VALUE #( product = ls_prod-Product plant = lv_plant
                            status  = gc_status-exists message = |이미 확장됨| ) TO rt_result.
          ENDIF.
          CONTINUE.
        ENDIF.

        APPEND extend_one( iv_matnr = ls_prod-Product
                           iv_plant = lv_plant
                           iv_test  = iv_test ) TO rt_result.
      ENDLOOP.
    ENDLOOP.

  ENDMETHOD.


  METHOD extend_one.
    " [수정 #1] as-is와 같은 값만 넣음
    "   headdata  : material_long, purchase_view, mrp_view
    "   plantdata : plant, mrp_type, availcheck   (plantdatax: plant + mrp_type/availcheck = X)
    "   이익센터 등 나머지는 넣지 않음 (as-is와 동일하게 빈 값)
    DATA ls_head      TYPE bapimathead.
    DATA ls_plant     TYPE bapi_marc.
    DATA ls_plantx    TYPE bapi_marcx.
    DATA ls_return    TYPE bapiret2.
    DATA lt_retmsg    TYPE STANDARD TABLE OF bapi_matreturn2 WITH EMPTY KEY.

    rs_result-product = iv_matnr.
    rs_result-plant   = iv_plant.

    DATA(ls_set) = get_setting( iv_matnr = iv_matnr iv_plant = iv_plant ).

    ls_head-material_long = iv_matnr.
    ls_head-purchase_view = abap_true.
    ls_head-mrp_view      = abap_true.

    ls_plant-plant      = iv_plant.
    ls_plant-mrp_type   = ls_set-mrp_type.
    ls_plant-availcheck = ls_set-availcheck.

    ls_plantx-plant      = iv_plant.
    ls_plantx-mrp_type   = abap_true.
    ls_plantx-availcheck = abap_true.

    CALL FUNCTION 'BAPI_MATERIAL_SAVEDATA'
      EXPORTING
        headdata       = ls_head
        plantdata      = ls_plant
        plantdatax     = ls_plantx
      IMPORTING
        return         = ls_return
      TABLES
        returnmessages = lt_retmsg.

    " 메시지 모으기: 오류(E/A)가 있으면 실패, 경고(W, 이익센터 등)는 메시지만 남김
    DATA(lv_error) = xsdbool( ls_return-type CA 'EA'
                              OR line_exists( lt_retmsg[ type = 'E' ] )
                              OR line_exists( lt_retmsg[ type = 'A' ] ) ).

    DATA lv_msg TYPE string.
    LOOP AT lt_retmsg INTO DATA(ls_rm) WHERE type CA 'EAW'.
      lv_msg = |{ lv_msg } [{ ls_rm-type }] { ls_rm-message }|.
    ENDLOOP.
    IF lv_msg IS INITIAL AND ls_return-message IS NOT INITIAL.
      lv_msg = ls_return-message.
    ENDIF.
    lv_msg = condense( lv_msg ).

    " 커밋 / 롤백 (BAPI 1회 = 1 LUW)
    "  우리 RAP BO 안이 아니므로 여기서 커밋해도 됨
    "  사내 표준이 zcl_wf_transaction_commit/rollback이면 그쪽으로 교체
    IF lv_error = abap_true.
      CALL FUNCTION 'BAPI_TRANSACTION_ROLLBACK'.
      rs_result-status  = gc_status-error.
      rs_result-message = COND #( WHEN lv_msg IS INITIAL THEN |플랜트 확장 실패| ELSE lv_msg ).

    ELSEIF iv_test = abap_true.
      " 테스트: BAPI 체크까지만 하고 저장하지 않음
      CALL FUNCTION 'BAPI_TRANSACTION_ROLLBACK'.
      rs_result-status  = gc_status-test.
      rs_result-message = |테스트: 체크 통과 (저장 안 함){ COND #( WHEN lv_msg IS NOT INITIAL THEN | { lv_msg }| ) }|.

    ELSE.
      CALL FUNCTION 'BAPI_TRANSACTION_COMMIT'
        EXPORTING wait   = abap_true                 " 업데이트 태스크 완료까지 대기
        IMPORTING return = ls_return.
      IF ls_return-type CA 'EA'.
        rs_result-status  = gc_status-error.
        rs_result-message = |커밋 실패: { ls_return-message }|.
      ELSE.
        rs_result-status  = gc_status-success.
        rs_result-message = |플랜트 확장 완료{ COND #( WHEN lv_msg IS NOT INITIAL THEN | { lv_msg }| ) }|.
      ENDIF.
    ENDIF.
  ENDMETHOD.


  METHOD get_setting.
    " TODO: as-is에서 ls_set(mrp_type, availcheck)을 가져오는 로직을 그대로 옮기세요
    "   (설정 테이블, 고정값, zif_mrmd_supplyinfo 등)
    "   값이 비면 BAPI가 MTVFP 필수 오류로 거절합니다.
    CLEAR rs_setting.
  ENDMETHOD.

ENDCLASS.
