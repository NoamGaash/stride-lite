# התשתית של הסדנה

שום דבר לא נפרס מהתיקייה הזו. הסדנה מריצה את הפרויקטים שלה משני ריפויים משלה, שבהם
המתחזקים שלה עוברים על כל שינוי:

| מה | איפה |
|---|---|
| שרת ה-ClickHouse (Kamatera, רשת פנימית בלבד), ההגדרות שלו ובאקט הגיבוי | [hasadna-iac](https://github.com/hasadna/hasadna-iac), `modules/openbus/stride_lite.tf` ([#5](https://github.com/hasadna/hasadna-iac/pull/5)) |
| ה-API, המיגרציות וה-ingest, כ-images ש-ArgoCD מסנכרן | [hasadna-k8s](https://github.com/hasadna/hasadna-k8s), `apps/openbus` |

ה-image נבנה מהריפו הזה ב-CI. עותקים של הקבצים האלה לא נשמרים כאן בכוונה, כי הם היו מתרחקים
ממה שהסדנה מריצה בפועל.

## איך התשתית של הסדנה עובדת

| | איך | איפה רואים |
|---|---|---|
| **שרתים, DNS, באקטים, סודות ב-Vault** | Terraform ב-hasadna-iac. ‏Atlantis מריץ plan ו-apply מתוך ה-pull request | [`atlantis.yaml`](https://github.com/hasadna/hasadna-iac/blob/main/atlantis.yaml) |
| **מה שרץ ב-cluster** | charts של Helm ב-hasadna-k8s, תיקייה לכל אחד תחת `apps/`. ‏ArgoCD מחיל את מה שנמצא ב-`master`; אף שרת לא מושך קוד מ-GitHub | [`docs/argocd.md`](https://github.com/hasadna/hasadna-k8s/blob/master/docs/argocd.md) |
| **גרסה חדשה של אפליקציה** | ה-CI של האפליקציה דוחף image, ואז רושם את ה-tag שלו ב-`values-hasadna-auto-updated.yaml` ב-hasadna-k8s, עם deploy key | [ה-CI של open-bus-stride-api](https://github.com/hasadna/open-bus-stride-api/blob/main/.github/workflows/ci.yml) |
| **ערך מ-Terraform בתוך chart** | `~iac:key~`, מתוך `kubernetes_tf_outputs` של המודול. **מפתח שלא קיים הופך למחרוזת ריקה**, ולכן ה-Terraform קודם | [`plugin.py`](https://github.com/hasadna/hasadna-k8s/blob/master/apps/hasadna-argocd/plugin/hasadna_argocd_plugin/plugin.py) |
| **סוד בתוך chart** | `~vault:path:key~`, כבר מקודד ב-base64, ולכן רק בתוך `data` של `Secret` | אותו קובץ |
| **מסד נתונים** | לבד על שרת Kamatera משלו; ה-cluster מגיע אליו ברשת הפנימית | [`stride_db_server.tf`](https://github.com/hasadna/hasadna-iac/blob/main/modules/openbus/stride_db_server.tf) |
| **SSH לשרת** | דרך שרת הגישה. הכניסה הראשונה לשרת חדש היא עם הסיסמה ש-Kamatera יצר, והיא מתקינה את המפתחות | [`rke2.tf`](https://github.com/hasadna/hasadna-iac/blob/main/modules/hasadna/rke2.tf), ‏`rke2_init_ssh` |
| **ניטור** | Prometheus ב-cluster קורא מהשרתים לפי `ScrapeConfig`; ‏StatusCake בודק כתובות ציבוריות מבחוץ | `apps/monitoring` ב-hasadna-k8s, [`statuscake.tf`](https://github.com/hasadna/hasadna-iac/blob/main/modules/openbus/statuscake.tf) |
| **דיסק ל-pod** | מוגדר ב-Terraform, לא ב-chart | [`storage.tf`](https://github.com/hasadna/hasadna-iac/blob/main/modules/hasadna/storage.tf) |

## מה רץ איפה

| | מריץ | למה כך |
|---|---|---|
| ה-Deployment ‏`stride-lite-api` | פקודת ברירת המחדל של ה-image, ה-API | בלי מצב, אז אפשר להחליף אותו בכל רגע |
| ה-Deployment ‏`stride-lite-jobs`, ‏`Recreate` | init container ‏`scripts/apply-all.sh`, ואחריו `scripts/schedule.sh` | כותב אחד בכל רגע: השרשרת מנפיקה מזהים כ-`max(id) + row_number()`, ושני כותבים במקביל נותנים מזהה אחד לשתי שורות. המיגרציות מסתיימות לפני שה-jobs מתחילים, ה-jobs חולקים את מנעולי ה-`flock` של pod אחד, ו-pod של גרסה חדשה מתחיל רק אחרי שהישן נעצר |

`scripts/schedule.sh` מריץ את הטעינה הראשונה פעם אחת (ניתנת להמשך: הטבלה `first_load`
ב-DB רושמת כל שלב), catch-up כל שעה ו-GTFS כל יום. ה-pod לא שומר שום דבר על דיסק.

## מה ה-image קורא

| משתנה | בשביל |
|---|---|
| `CH_URL`, `CH_USER`, `CH_PASSWORD`, `CH_DB` | ה-API (`api/src/ch.ts`) |
| `CH_CLIENT` | הסקריפטים, למשל `clickhouse client --host … --user … --password …` |
| `BACKUP_URL` | `scripts/first-load.sh` משחזר ממנו לתוך DB ריק |
| `ARCHIVE_BUCKET` | `scripts/gtfs-archive.sh`, `scripts/naim-rt-request.sh` |
| `API_URL` | `scripts/check-production.sh` |
| `LOCK_DIR` | איפה `scripts/schedule.sh` שומר את המנעולים שלו |

## המעבר לשם

השרת וה-chart נמצאים ב-review, ועוד לא רץ שם כלום. הסדר חשוב, כי כל צעד קורא את מה שהקודם כתב:

1. **מריצים apply ל-[hasadna-iac#5](https://github.com/hasadna/hasadna-iac/pull/5)**: השרת עם
   ClickHouse, הסיסמאות ב-Vault, רשומת ה-DNS ובאקט הגיבוי.
2. **`strideLiteImage` ב-[hasadna-k8s#56](https://github.com/hasadna/hasadna-k8s/pull/56) מצביע על
   image שנבנה מה-`main` של הריפו הזה**, וממזגים את #56. ‏`strideLite.enabled` הוא `false`, ולכן זה
   לא מפעיל כלום.
3. **`strideLite.enabled: true`**. ה-pod של ה-jobs מתקין את הסכמה, משחזר את הגיבוי הציבורי (כ-270
   GB), משלים את הפער מאז הגיבוי ומפרסם עותק לבאקט של הסדנה. אם הוא מוחלף באמצע, הוא ממשיך מהשלב
   האחרון שהסתיים.
4. **`API_URL=https://open-bus-api.hasadna.org.il scripts/check-production.sh` עובר.**
5. **הלקוחות עוברים לכתובת החדשה, והשרת ב-AWS נכבה ידנית.** עד אז הוא ממשיך להתעדכן מ-`main`.

מה שרק הסדנה יכולה לענות עליו:

- האם `172.16.0.17` פנויה ברשת הפנימית?
- האם מקובל להתקין את ClickHouse דרך `remote-exec` של Terraform?
- האם האימות של letsencrypt עובר דרך ה-proxy של Cloudflare, שהכתובת הזו צריכה בשביל ה-cache?
- מה מעדכן את ה-tag של ה-image: deploy key לריפו הזה, או Argo CD Image Updater?
