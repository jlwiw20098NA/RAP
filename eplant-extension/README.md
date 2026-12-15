# 자재 E 플랜트 확장 (I_ProductTP_2)

대상 자재 중 지정한 E 플랜트가 **없는 것만** 표준 RAP BO `I_ProductTP_2`에 EML로 플랜트를 생성합니다.
`BAPI_MATERIAL_SAVEDATA`를 쓰지 않습니다.

> 이름, 로그 오브젝트, 필드는 예시입니다. 코드의 `TODO`를 실제 값으로 바꾸세요.

## 구성

| 파일 | 오브젝트 | 역할 |
|---|---|---|
| `zcl_mrmd_plant_ext.clas.abap` | 클래스 `ZCL_MRMD_PLANT_EXT` | **공통 로직** (조회 → 없는 조합 계산 → EML 생성 → 자재 단위 커밋) |
| `zmrmd_r_plant_ext.prog.abap` | 리포트 `ZMRMD_R_PLANT_EXT` | Web GUI 화면. 공통 메서드 호출 후 ALV 표시 |
| `zcl_mrmd_plant_ext_job.clas.abap` | 클래스 `ZCL_MRMD_PLANT_EXT_JOB` | Application Job. 공통 메서드 호출 후 애플리케이션 로그 기록 |

```
[ZMRMD_R_PLANT_EXT (Web GUI)]     [ZCL_MRMD_PLANT_EXT_JOB (Application Job)]
        선택 화면 → ALV                    잡 파라미터 → 애플리케이션 로그
                 └──────── ZCL_MRMD_PLANT_EXT=>EXTEND_E_PLANTS ────────┘
                                         │ EML
                                  I_ProductTP_2 (표준 RAP BO)
```

업무 로직은 공통 클래스 한 곳에만 있습니다. 화면과 잡은 입력과 결과 표시만 다릅니다.
abstract entity는 필요 없습니다 (우리 BO의 파라미터 action이 없음).

## 처리 흐름 (`EXTEND_E_PLANTS`)

1. `I_Plant`에서 대상 E 플랜트 확정 (`S_WERKS` 범위, 기본 `E*`)
2. `I_Product`에서 대상 자재 조회
3. `I_ProductPlantBasic`에서 이미 있는 (자재, 플랜트) 조회 (`WITH PRIVILEGED ACCESS`)
4. 참조 플랜트를 지정했으면 `I_ProductTP_2`에서 그 플랜트 값 읽기
5. 자재마다 없는 플랜트만 `CREATE BY \_ProductPlant` → `COMMIT ENTITIES`
   - 자재 단위 커밋: 한 자재가 실패해도 다른 자재는 저장
   - 테스트 실행(`P_TEST`)이면 생성 요청 체크만 하고 `ROLLBACK ENTITIES`

결과 상태: `S` 성공 / `E` 오류 / `T` 테스트 / `I` 이미 있음

## 시스템에서 확인해야 할 것 (TODO)

| 항목 | 위치 | 확인 방법 |
|---|---|---|
| 엔티티 alias (`Product`, `ProductPlant`) | 공통 클래스 | ADT에서 `I_PRODUCTTP_2` BDEF 열기 |
| association 이름 (`_ProductPlant`) | 공통 클래스 | 같은 BDEF |
| `reported` 컴포넌트 이름 (`productplant`, `product`) | 공통 클래스 | alias를 소문자로 |
| **플랜트 생성 필수 필드** | 공통 클래스 `%target`, `FIELDS ( ... )` | MM01로 같은 자재유형을 해당 플랜트에 확장할 때 필수 필드 |
| 하위 뷰(MRP, 구매, 저장위치, 평가) 필요 여부 | 공통 클래스 | 필요하면 `ENTITY ProductPlant CREATE BY \_ProductPlantMRP ...` 등을 `%cid_ref`로 추가 |
| 애플리케이션 로그 오브젝트 `ZMRMD_LOG` / `PLANT_EXT` | 잡 클래스 | ADT → Application Log Object 생성 |
| `IF_APJ_RT_RUN` 사용 가능 여부 | 잡 클래스 | 아래 대안 참고 |

## 활성화·설정 순서

1. 애플리케이션 로그 오브젝트 생성
2. `ZCL_MRMD_PLANT_EXT` → TODO 반영 후 활성화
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
    DATA p_refwk TYPE werks_d.
    DATA p_test  TYPE abap_bool VALUE abap_true.
ENDCLASS.

CLASS zcl_mrmd_plant_ext_job IMPLEMENTATION.
  METHOD if_apj_rt_run~execute.
    DATA(lt_result) = zcl_mrmd_plant_ext=>extend_e_plants( it_matnr     = s_matnr
                                                           it_plant     = s_werks
                                                           iv_ref_plant = p_refwk
                                                           iv_test      = p_test ).
    " 로그 기록은 기존 클래스와 동일
  ENDMETHOD.
ENDCLASS.
```

## 알아둘 점

- **테스트 실행의 한계**: `P_TEST`는 생성 요청 단계(interaction phase) 체크만 합니다. `COMMIT ENTITIES` 때만 실행되는 저장 단계 체크는 잡히지 않습니다. 테스트에서 통과해도 실제 실행에서 오류가 날 수 있습니다.
- **잠금**: 다른 사용자가 MM02로 자재를 열고 있으면 그 자재는 오류(`E`)로 남고 다른 자재는 계속 처리됩니다. 다시 실행하면 없는 플랜트만 다시 시도합니다.
- **권한**: `I_ProductTP_2`는 실행 사용자의 자재 마스터 권한을 확인합니다. 잡 실행 사용자에게 대상 플랜트의 자재 변경 권한이 있어야 합니다.
- **대량 처리**: 자재마다 커밋하므로 건수가 많으면 시간이 걸립니다. 잡으로 실행하세요.
