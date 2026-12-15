# 자재 E 플랜트 확장

대상 자재 중 지정한 E 플랜트가 **없는 것만** `BAPI_MATERIAL_SAVEDATA`로 플랜트를 생성합니다 (as-is와 동일).

> [수정 #1] 2026-12-15 처음에는 `I_ProductTP_2`(EML)로 구현했으나, 이 시스템에서는 한 LUW로 처리할 수 없어 BAPI로 바꿨습니다.
> 이유는 아래 "I_ProductTP_2를 쓰지 않은 이유"를 보세요.
>
> 이름, 로그 오브젝트, 필드는 예시입니다. 코드의 `TODO`를 실제 값으로 바꾸세요.

## 구성

| 파일 | 오브젝트 | 역할 |
|---|---|---|
| `zcl_mrmd_plant_ext.clas.abap` | 클래스 `ZCL_MRMD_PLANT_EXT` | **공통 로직** (조회 → 없는 조합 계산 → BAPI 호출 → 자재×플랜트 단위 커밋) |
| `zmrmd_r_plant_ext.prog.abap` | 리포트 `ZMRMD_R_PLANT_EXT` | Web GUI 화면. 공통 메서드 호출 후 ALV 표시 |
| `zcl_mrmd_plant_ext_job.clas.abap` | 클래스 `ZCL_MRMD_PLANT_EXT_JOB` | Application Job. 공통 메서드 호출 후 애플리케이션 로그 기록 |

```
[ZMRMD_R_PLANT_EXT (Web GUI)]     [ZCL_MRMD_PLANT_EXT_JOB (Application Job)]
        선택 화면 → ALV                    잡 파라미터 → 애플리케이션 로그
                 └──────── ZCL_MRMD_PLANT_EXT=>EXTEND_E_PLANTS ────────┘
                                         │
                              BAPI_MATERIAL_SAVEDATA
                              BAPI_TRANSACTION_COMMIT / ROLLBACK
```

업무 로직은 공통 클래스 한 곳에만 있습니다. 화면과 잡은 입력과 결과 표시만 다릅니다.
abstract entity는 필요 없습니다 (우리 BO의 파라미터 action이 없음).

## 처리 흐름 (`EXTEND_E_PLANTS`)

1. `I_Plant`에서 대상 E 플랜트 확정 (`S_WERKS` 범위, 기본 `E*`). 범위가 `CP`여도 실제 플랜트 코드만 남음
2. `I_Product`에서 대상 자재 조회
3. `I_ProductPlantBasic`에서 이미 있는 (자재, 플랜트) 조회 (`WITH PRIVILEGED ACCESS`)
4. 없는 (자재, 플랜트)마다 `EXTEND_ONE`:
   - `BAPI_MATERIAL_SAVEDATA` 1회 호출 = 1 LUW
   - 오류(E/A) → `BAPI_TRANSACTION_ROLLBACK`
   - 테스트 실행(`P_TEST`) → 체크만 하고 `BAPI_TRANSACTION_ROLLBACK`
   - 정상 → `BAPI_TRANSACTION_COMMIT` (`WAIT = 'X'`)
   - 경고(W, 예: 이익센터 미지정)는 실패로 보지 않고 메시지만 남김

결과 상태: `S` 성공 / `E` 오류 / `T` 테스트 / `I` 이미 있음

### BAPI에 넣는 값 (as-is와 동일)

| 구조 | 필드 | 값 |
|---|---|---|
| `headdata` | `material_long` | 자재번호 |
| | `purchase_view`, `mrp_view` | `X` |
| `plantdata` | `plant` | E 플랜트 |
| | `mrp_type`, `availcheck` | `GET_SETTING`이 돌려주는 값 |
| `plantdatax` | `plant` | E 플랜트 |
| | `mrp_type`, `availcheck` | `X` |

이익센터 등 나머지 필드는 넣지 않습니다 (as-is처럼 빈 값).

## 시스템에서 확인해야 할 것 (TODO)

| 항목 | 위치 | 내용 |
|---|---|---|
| **`GET_SETTING`** | 공통 클래스 | as-is에서 `ls_set`(MRP 유형, 가용성 점검)을 가져오는 로직을 그대로 옮기기. **비어 있으면 MTVFP 필수 오류로 거절됨** |
| 자재 조회 추가 조건 | 공통 클래스 2단계 | as-is의 자재유형 등 조건 |
| 커밋/롤백 방식 | 공통 클래스 `EXTEND_ONE` | 사내 표준이 `zcl_wf_transaction_commit/rollback`이면 교체 |
| 애플리케이션 로그 오브젝트 `ZMRMD_LOG` / `PLANT_EXT` | 잡 클래스 | ADT → Application Log Object 생성 |
| `IF_APJ_RT_RUN` 사용 가능 여부 | 잡 클래스 | 아래 대안 참고 |

## I_ProductTP_2를 쓰지 않은 이유 [수정 #1]

테스트 결과 (이 시스템 기준):

| 시도 | 결과 |
|---|---|
| ProductPlant만 생성 (`CREATE BY \_ProductPlant`) | 요청 단계 성공, **커밋 실패**: MARC-MTVFP(가용성 점검) 필수 |
| ProductPlant에 `AvailabilityCheckType` 추가 | 불가: ProductPlant 엔티티에 해당 필드 없음 |
| 같은 LUW에서 SupplyPlanning 생성 (`%cid_ref` 또는 부모 키) | 실패: `Product/Plant is a key and cannot be initial`, `%fail-cause` = dependency(424) |
| SupplyPlanning을 UPDATE | 실패: 인스턴스 없음 (자동 생성 안 됨) |
| 플랜트를 먼저 커밋 후 SupplyPlanning 생성 | 불가: 플랜트 커밋 자체가 MTVFP 필수로 실패 |

→ 플랜트 생성에 필요한 MTVFP를 같은 LUW에서 넣을 방법이 없어, 플랜트 + MRP 유형 + 가용성 점검을 한 번에 저장하는 BAPI를 사용합니다.
SAP Note 등으로 `I_ProductTP_2`의 SupplyPlanning 생성 문제가 해결되면 `EXTEND_ONE`만 EML로 바꾸면 됩니다 (화면·잡은 수정 불필요).

아래 절은 그때 참고할 EML 작성 규칙입니다.

## 참고: I_ProductTP_2 EML 작성 규칙 (시도 기록)


플랜트를 만들면서 MRP(공급계획) 같은 하위 엔티티 값도 넣을 때의 작성 규칙입니다.

### 자주 하는 실수

```abap
" 잘못된 예
MODIFY ENTITIES OF i_producttp_2
  ENTITY Product
    CREATE BY \_ProductPlant FIELDS ( Plant )
    WITH VALUE #( ( Product = <ls_row>-matnr
                    %target = VALUE #( ( %cid  = |{ sy-tabix }|
                                         Plant = ls_range-low
                                         _ProductPlantSupplyPlanning = VALUE #( ( MRPType = ... ) ) ) ) ) )
  ...
IF ls_fail IS NOT INITIAL.
  lv_ok = abap_false.
ENDIF.
```

| 문제 | 설명 |
|---|---|
| **`%target` 안에 하위 엔티티 중첩** (가장 중요) | EML의 `%target`에는 그 엔티티(ProductPlant)의 필드만 들어갑니다. 하위 엔티티는 `ENTITY ProductPlant CREATE BY \_ProductPlantSupplyPlanning`로 **따로** 만들고 `%cid_ref`로 연결해야 합니다. 중첩하면 문법 오류가 나거나 값이 무시됩니다. |
| `FIELDS`에 없는 필드 | `FIELDS ( ... )`에 적은 필드만 `%control`이 켜집니다. 적지 않은 필드는 무시됩니다. |
| `Plant = ls_range-low` | 범위가 `CP 'E*'`면 `low`는 실제 플랜트가 아니라 패턴입니다. `I_Plant`로 확정한 실제 플랜트를 넣으세요. |
| `%cid = \|{ sy-tabix }\|` | `sy-tabix`는 LOOP에 따라 바뀌고 값이 겹칠 수 있습니다. `%cid_ref`로 연결해야 하므로 의미 있는 유일한 값(자재 단위 MODIFY면 플랜트 코드)을 쓰세요. |
| 실패 시 `lv_ok`만 변경 | 버퍼에 반쯤 만든 데이터가 남아 다음 `COMMIT ENTITIES` 때 함께 저장될 수 있습니다. `ROLLBACK ENTITIES`를 하고 `REPORTED` 메시지를 꺼내세요. |

### 올바른 예

```abap
DATA(lv_cid) = CONV abp_behv_cid( lv_plant ).        " lv_plant: I_Plant로 확정한 실제 플랜트

MODIFY ENTITIES OF i_producttp_2
  " 1) 기존 자재에 플랜트 생성
  ENTITY Product
    CREATE BY \_ProductPlant
      FIELDS ( Plant )
      WITH VALUE #( ( Product = <ls_row>-matnr                    " 기존 자재 → 키로 지정
                      %target = VALUE #( ( %cid  = lv_cid
                                           Plant = lv_plant ) ) ) )
  " 2) 방금 만든 플랜트 아래 MRP(공급계획) 데이터 생성
  ENTITY ProductPlant
    CREATE BY \_ProductPlantSupplyPlanning
      FIELDS ( MRPType MRPResponsible LotSizingProcedure AvailabilityCheckType )
      WITH VALUE #( ( %cid_ref = lv_cid                           " 같은 요청에서 만든 부모 → %cid_ref
                      %target  = VALUE #( ( %cid                  = |{ lv_cid }_SP|
                                            MRPType               = ls_set-mrp_type
                                            MRPResponsible        = ls_set-mrp_ctrler
                                            LotSizingProcedure    = ls_set-lotsizekey
                                            AvailabilityCheckType = ls_set-availcheck ) ) ) )
  MAPPED   DATA(ls_map)
  FAILED   DATA(ls_fail)
  REPORTED DATA(ls_rep).

IF ls_fail IS NOT INITIAL.
  lv_ok = abap_false.
  " 메시지 꺼내기 (컴포넌트 이름 = 엔티티 alias 소문자)
  LOOP AT ls_rep-productplant INTO DATA(ls_r1) WHERE %msg IS BOUND.
    APPEND ls_r1-%msg->if_message~get_text( ) TO lt_msg.
  ENDLOOP.
  LOOP AT ls_rep-productplantsupplyplanning INTO DATA(ls_r2) WHERE %msg IS BOUND.
    APPEND ls_r2-%msg->if_message~get_text( ) TO lt_msg.
  ENDLOOP.
  ROLLBACK ENTITIES.                                   " 버퍼 정리
ELSE.
  COMMIT ENTITIES RESPONSE OF i_producttp_2
    FAILED DATA(ls_cfail) REPORTED DATA(ls_crep).
  IF sy-subrc <> 0 OR ls_cfail IS NOT INITIAL.
    lv_ok = abap_false.
    " ls_crep 메시지 꺼내기 (위와 동일)
    ROLLBACK ENTITIES.
  ENDIF.
ENDIF.
```

### 규칙 정리

| 부모 | 지정 방법 |
|---|---|
| 이미 DB에 있는 인스턴스 (기존 자재) | 키 (`Product = ...`) |
| 같은 `MODIFY` 안에서 방금 만든 인스턴스 (새 플랜트) | `%cid_ref = <부모의 %cid>` |

**`I_ProductTP_2`의 키 필드 (테스트로 확인)**
- 하위 엔티티의 `Product`, `Plant`는 readonly라 `FIELDS ( ... )`에 넣으면 활성화 오류 (`cannot be modified`)
- 대신 `%target`에 **값으로만** 넣음 (`FIELDS`에는 바꿀 필드만)
- 빼면 `Property Product is a key and cannot be initial` 오류
- `%fail-cause`의 base value 424 = dependency (부모 인스턴스 문제로 함께 실패)

### 시스템에서 확인할 것

- **이름**: `ProductPlant`, `_ProductPlantSupplyPlanning`, reported 컴포넌트 `productplantsupplyplanning`이 BDEF와 같은지 확인하세요. 다르면 활성화 오류가 납니다.
- **필드 위치**: `AvailabilityCheckType`(MARC-MTVFP)이 SupplyPlanning이 아니라 **ProductPlant 쪽**에 있을 수 있습니다. 그렇다면 1)의 `FIELDS`와 `%target`으로 옮기세요.
- **하위 엔티티 자동 생성 여부**: 플랜트를 만들 때 1:1 하위 엔티티가 자동으로 함께 만들어지는 구조면, 2)의 CREATE에서 "이미 있음" 오류가 납니다. 그때는 CREATE 대신 UPDATE로 바꿉니다. 같은 요청 안에서 방금 만든 인스턴스는 키 대신 `%cid_ref`로 지정합니다.
  ```abap
  ENTITY ProductPlantSupplyPlanning
    UPDATE FIELDS ( MRPType MRPResponsible LotSizingProcedure AvailabilityCheckType )
    WITH VALUE #( ( Product = <ls_row>-matnr  Plant = lv_plant  MRPType = ... ) )
  ```

## 활성화·설정 순서

1. 애플리케이션 로그 오브젝트 생성
2. `ZCL_MRMD_PLANT_EXT` → TODO 반영(특히 `GET_SETTING`) 후 활성화
3. `ZMRMD_R_PLANT_EXT` → 텍스트 요소·선택 텍스트 입력 → 테스트 실행(`P_TEST` 체크)으로 확인
4. `ZCL_MRMD_PLANT_EXT_JOB` 활성화
5. ADT → **Application Job Catalog Entry** 생성 (클래스: `ZCL_MRMD_PLANT_EXT_JOB`)
6. ADT → **Application Job Template** 생성 (카탈로그 지정, 기본값 입력)
7. Fiori **Application Jobs** 앱에서 템플릿으로 잡 예약 → 로그 확인

## 테스트 순서

1. 화면에서 자재 1건, 플랜트 1건, `P_TEST` 체크 → 상태 `T`인지 확인
2. 같은 조건으로 `P_TEST` 해제 → 상태 `S`, MM03에서 플랜트 확장 확인
3. 다시 실행 + `P_EXIST` 체크 → 상태 `I` (이미 있음)
4. 필수 필드를 일부러 빼서 실행 → 상태 `E`와 메시지 확인
5. 잡으로 같은 조건 실행 → Application Jobs 앱의 로그 확인

## `IF_APJ_RT_RUN` 대안 (지원되는 시스템이면)

파라미터를 public 속성으로 정의하고 메서드 하나만 구현합니다.

```abap
CLASS zcl_mrmd_plant_ext_job DEFINITION PUBLIC FINAL CREATE PUBLIC.
  PUBLIC SECTION.
    INTERFACES if_apj_rt_run.
    DATA s_matnr TYPE zcl_mrmd_plant_ext=>tt_matnr_range.
    DATA s_werks TYPE zcl_mrmd_plant_ext=>tt_plant_range.
    DATA p_test  TYPE abap_bool VALUE abap_true.
ENDCLASS.

CLASS zcl_mrmd_plant_ext_job IMPLEMENTATION.
  METHOD if_apj_rt_run~execute.
    DATA(lt_result) = zcl_mrmd_plant_ext=>extend_e_plants( it_matnr     = s_matnr
                                                           it_plant     = s_werks
                                                           iv_test      = p_test ).
    " 로그 기록은 기존 클래스와 동일
  ENDMETHOD.
ENDCLASS.
```

## 알아둘 점

- **테스트 실행**: `P_TEST`는 BAPI를 호출해 체크한 뒤 `BAPI_TRANSACTION_ROLLBACK`으로 저장하지 않습니다. 업데이트 태스크 단계의 오류는 잡히지 않으므로, 테스트에서 통과해도 실제 실행에서 오류가 날 수 있습니다.
- **잠금**: 다른 사용자가 MM02로 자재를 열고 있으면 그 자재는 오류(`E`)로 남고 다른 자재는 계속 처리됩니다. 다시 실행하면 없는 플랜트만 다시 시도합니다.
- **권한**: BAPI는 실행 사용자의 자재 마스터 권한을 확인합니다. 잡 실행 사용자에게 대상 플랜트의 자재 변경 권한이 있어야 합니다.
- **대량 처리**: 자재 × 플랜트마다 커밋(`WAIT = 'X'`)하므로 건수가 많으면 시간이 걸립니다. 잡으로 실행하세요.
- **커밋 단위**: E001은 성공하고 E002는 실패하면 E001만 저장됩니다. 다시 실행하면 없는 플랜트(E002)만 다시 시도합니다.
- **이익센터 경고**: as-is처럼 이익센터를 비워 두므로 경고 메시지가 결과에 함께 남습니다. 실패가 아닙니다.
