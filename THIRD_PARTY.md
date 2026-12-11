# 사용한 오픈소스 / 외부 도구

라이선스는 일반적으로 알려진 기준으로 적었습니다. 정확한 버전별 라이선스는 각 프로젝트 문서에서 확인하세요.

| 이름 | 용도 | 라이선스 | 출처 |
|---|---|---|---|
| Terraform | 인프라 코드(IaC) 실행 | BUSL 1.1 (1.6 이상) / MPL 2.0 (1.5 이하) | https://github.com/hashicorp/terraform |
| terraform-provider-cloudstack | CloudStack 리소스 관리 | MPL 2.0 | https://github.com/cloudstack/terraform-provider-cloudstack |
| Nginx | 리버스 프록시, 캐시 | BSD-2-Clause | https://nginx.org |
| Redis (Ubuntu 24.04 패키지) | 좌석 재고, 데이터 저장 | BSD-3-Clause (패키지 7.0 기준) | https://redis.io |
| Flask | 예매 웹 앱 | BSD-3-Clause | https://github.com/pallets/flask |
| redis-py | Python Redis 클라이언트 | MIT | https://github.com/redis/redis-py |
| Apache Bench (ab) | 부하 테스트 | Apache-2.0 | https://httpd.apache.org |
| gitleaks | 시크릿 탐지 | MIT | https://github.com/gitleaks/gitleaks |
| Trivy | IaC 설정 정적 분석 | Apache-2.0 | https://github.com/aquasecurity/trivy |
| cloud-init | VM 초기 설정 | Apache-2.0 / GPL-3.0 | https://github.com/canonical/cloud-init |
| ufw | 호스트 방화벽 | GPL-3.0 | https://launchpad.net/ufw |
| Mermaid CLI | 보고서 도식 생성 | MIT | https://github.com/mermaid-js/mermaid-cli |
| Ubuntu 24.04 | VM 운영체제 | 각 패키지별 오픈소스 라이선스 | https://ubuntu.com |

## 코드 작성에 쓴 AI

Claude (Anthropic)로 코드와 문서 초안을 작성했고 직접 실행·검증했습니다. 자세한 내용은 ai-log.md를 참고하세요.
