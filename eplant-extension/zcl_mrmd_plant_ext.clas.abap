"! 자재의 E 플랜트 확장 (공통 로직)
"! - 대상 자재 중 지정한 E 플랜트가 없는 것만 I_ProductTP_2(EML)로 플랜트를 생성
"! - Web GUI 리포트(ZMRMD_R_PLANT_EXT)와 Application Job(ZCL_MRMD_PLANT_EXT_JOB)이 모두 이 메서드만 호출
"! - 커밋은 자재 단위 (한 자재 실패가 다른 자재 저장을 막지 않게)
"!
"! TODO 표시: I_ProductTP_2의 엔티티 alias / association / 필드명은 시스템 BDEF로 확인 필요
"!   ADT: Ctrl+Shift+A → I_PRODUCTTP_2 (Behavior Definition)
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

    "! @parameter it_matnr     | 대상 자재 범위
    "! @parameter it_plant     | 대상 E 플랜트 범위 (예: E* 또는 E001, E002)
    "! @parameter iv_ref_plant | 참조 플랜트: 지정하면 이 플랜트의 값을 복사 (없으면 기본값만)
    "! @parameter iv_test      | X = 테스트 실행 (EML 체크만 하고 저장하지 않음)
    "! @parameter iv_show_exist| X = 이미 있는 조합도 결과에 표시
    CLASS-METHODS extend_e_plants
      IMPORTING it_matnr         TYPE tt_matnr_range
                it_plant         TYPE tt_plant_range
                iv_ref_plant     TYPE werks_d OPTIONAL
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
ENDCLASS.


CLASS zcl_mrmd_plant_ext IMPLEMENTATION.

  METHOD extend_e_plants.

    "---------------------------------------------------------------
    " 1. 대상 E 플랜트 확정 (범위 → 실제 존재하는 플랜트 목록)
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
      " TODO: 자재유형 등 추가 조건이 있으면 여기 (예: AND ProductType IN @...)
    IF lt_product IS INITIAL.
      APPEND VALUE #( status = gc_status-error message = |대상 자재가 없습니다| ) TO rt_result.
      RETURN.
    ENDIF.

    "---------------------------------------------------------------
    " 3. 이미 있는 (자재, 플랜트) 조합
    "    I_ProductPlantBasic에 DCL이 걸려 있어 WITH PRIVILEGED ACCESS
    "---------------------------------------------------------------
    DATA lt_exist TYPE tt_pair.
    SELECT p~Product, p~Plant
      FROM I_ProductPlantBasic AS p
      INNER JOIN @lt_product AS m ON m~Product = p~Product
      WHERE p~Plant IN @it_plant
      INTO CORRESPONDING FIELDS OF TABLE @lt_exist
      WITH PRIVILEGED ACCESS.

    "---------------------------------------------------------------
    " 4. 참조 플랜트 값 (지정한 경우만)
    "    I_ProductTP_2에서 읽어서 새 플랜트에 복사
    "---------------------------------------------------------------
    DATA lt_ref_key TYPE TABLE FOR READ IMPORT i_producttp_2\\ProductPlant.   " TODO: alias 확인
    IF iv_ref_plant IS NOT INITIAL.
      lt_ref_key = VALUE #( FOR p IN lt_product ( Product = p-Product
                                                  Plant   = iv_ref_plant ) ).
      READ ENTITIES OF i_producttp_2
        ENTITY ProductPlant                                                    " TODO: alias 확인
          ALL FIELDS WITH lt_ref_key
        RESULT DATA(lt_ref).
      " 참조 플랜트가 없는 자재는 lt_ref에 없음 → 기본값만으로 생성 시도
    ENDIF.

    "---------------------------------------------------------------
    " 5. 자재 단위로: 없는 플랜트만 생성 → 커밋
    "---------------------------------------------------------------
    LOOP AT lt_product INTO DATA(ls_prod).

      DATA lt_create TYPE TABLE FOR CREATE i_producttp_2\_ProductPlant.        " TODO: association 확인
      CLEAR lt_create.
      DATA lt_target_plants TYPE tt_plant.
      CLEAR lt_target_plants.

      LOOP AT lt_plant INTO DATA(lv_plant).
        IF line_exists( lt_exist[ product = ls_prod-Product plant = lv_plant ] ).
          IF iv_show_exist = abap_true.
            APPEND VALUE #( product = ls_prod-Product plant = lv_plant
                            status  = gc_status-exists message = |이미 확장됨| ) TO rt_result.
          ENDIF.
          CONTINUE.
        ENDIF.
        APPEND lv_plant TO lt_target_plants.
      ENDLOOP.

      IF lt_target_plants IS INITIAL.
        CONTINUE.                         " 부족한 E 플랜트 없음
      ENDIF.

      " 참조 플랜트 값 (있으면)
      READ TABLE lt_ref INTO DATA(ls_ref)
        WITH KEY Product = ls_prod-Product.
      DATA(lv_has_ref) = xsdbool( sy-subrc = 0 ).

      " 생성 요청: 기존 자재는 키(Product)로, 플랜트마다 %target 한 행
      APPEND VALUE #(
        Product = ls_prod-Product
        %target = VALUE #( FOR w IN lt_target_plants
                           ( %cid  = w                       " 자재 단위 MODIFY라 플랜트만으로 유일
                             Plant = w
                             " ▼ 복사/기본값 필드 (TODO: BDEF의 필드명으로 맞추고 FIELDS 목록에도 추가)
                             " ProfitCenter            = COND #( WHEN lv_has_ref = abap_true THEN ls_ref-ProfitCenter
                             "                                   ELSE 'TODO' )
                             " PurchasingGroup         = COND #( WHEN lv_has_ref = abap_true THEN ls_ref-PurchasingGroup )
                             " AvailabilityCheckType   = COND #( WHEN lv_has_ref = abap_true THEN ls_ref-AvailabilityCheckType
                             "                                   ELSE '02' )
                           ) ) ) TO lt_create.

      MODIFY ENTITIES OF i_producttp_2
        ENTITY Product                                                         " TODO: alias 확인
          CREATE BY \_ProductPlant                                             " TODO: association 확인
            FIELDS ( Plant )            " TODO: 위에서 채운 필드를 여기에도 추가 (예: Plant ProfitCenter ...)
            WITH lt_create
        FAILED   DATA(ls_failed)
        REPORTED DATA(ls_reported).

      " 메시지 모으기 (interaction phase)
      DATA lv_msg TYPE string.
      CLEAR lv_msg.
      LOOP AT ls_reported-productplant INTO DATA(ls_rep_pp).                  " TODO: alias 확인
        IF ls_rep_pp-%msg IS BOUND.
          lv_msg = |{ lv_msg } { ls_rep_pp-%msg->if_message~get_text( ) }|.
        ENDIF.
      ENDLOOP.
      LOOP AT ls_reported-product INTO DATA(ls_rep_p).                         " TODO: alias 확인
        IF ls_rep_p-%msg IS BOUND.
          lv_msg = |{ lv_msg } { ls_rep_p-%msg->if_message~get_text( ) }|.
        ENDIF.
      ENDLOOP.

      IF ls_failed IS NOT INITIAL.
        " 생성 요청 단계에서 실패 (잠김, 필수값 누락 등) → 이 자재는 저장하지 않음
        ROLLBACK ENTITIES.
        LOOP AT lt_target_plants INTO lv_plant.
          APPEND VALUE #( product = ls_prod-Product plant = lv_plant
                          status  = gc_status-error
                          message = COND #( WHEN lv_msg IS INITIAL THEN |생성 요청 실패| ELSE condense( lv_msg ) ) )
                 TO rt_result.
        ENDLOOP.
        CONTINUE.
      ENDIF.

      IF iv_test = abap_true.
        " 테스트: 저장 단계 체크는 하지 않음 (COMMIT ENTITIES 때만 실행되는 체크는 여기서 안 잡힘)
        ROLLBACK ENTITIES.
        LOOP AT lt_target_plants INTO lv_plant.
          APPEND VALUE #( product = ls_prod-Product plant = lv_plant
                          status  = gc_status-test
                          message = |테스트: 생성 요청 통과 (저장 안 함)| ) TO rt_result.
        ENDLOOP.
        CONTINUE.
      ENDIF.

      " 저장 (자재 단위 커밋)
      COMMIT ENTITIES RESPONSE OF i_producttp_2
        FAILED   DATA(ls_cfailed)
        REPORTED DATA(ls_creported).

      IF ls_cfailed IS NOT INITIAL OR sy-subrc <> 0.
        CLEAR lv_msg.
        LOOP AT ls_creported-productplant INTO DATA(ls_crep_pp).               " TODO: alias 확인
          IF ls_crep_pp-%msg IS BOUND.
            lv_msg = |{ lv_msg } { ls_crep_pp-%msg->if_message~get_text( ) }|.
          ENDIF.
        ENDLOOP.
        LOOP AT ls_creported-product INTO DATA(ls_crep_p).                     " TODO: alias 확인
          IF ls_crep_p-%msg IS BOUND.
            lv_msg = |{ lv_msg } { ls_crep_p-%msg->if_message~get_text( ) }|.
          ENDIF.
        ENDLOOP.
        ROLLBACK ENTITIES.
        LOOP AT lt_target_plants INTO lv_plant.
          APPEND VALUE #( product = ls_prod-Product plant = lv_plant
                          status  = gc_status-error
                          message = COND #( WHEN lv_msg IS INITIAL THEN |저장 실패| ELSE condense( lv_msg ) ) )
                 TO rt_result.
        ENDLOOP.
      ELSE.
        LOOP AT lt_target_plants INTO lv_plant.
          APPEND VALUE #( product = ls_prod-Product plant = lv_plant
                          status  = gc_status-success
                          message = |플랜트 확장 완료| ) TO rt_result.
        ENDLOOP.
      ENDIF.

    ENDLOOP.

  ENDMETHOD.

ENDCLASS.
