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
| `CH_CLIENT` | הסקריפטים, למשל `clickhouse client --host …` |
| `CLICKHOUSE_USER`, `CLICKHOUSE_PASSWORD` | `clickhouse client` עצמו, כדי שהסיסמה לא תופיע בשום שורת פקודה |
| `BACKUP_URL` | `scripts/first-load.sh` משחזר ממנו לתוך DB ריק |
| `BACKUP_PUBLISH` | לאן `scripts/first-load.sh` מפרסם את העותק שלו כשהטעינה מסתיימת |
| `BACKUP_DB` | שם ה-DB בתוך הגיבוי, כשהוא לא `CH_DB`. בעותק שפורסם הוא `stride` |
| `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY` | `scripts/backup.sh`, לשני הבאקטים |
| `MAX_DAYS`, `GTFS_ARCHIVE` | `ingest/gtfs.sh`: כמה ימים חסרים ריצה אחת טוענת (40), ואיפה הפידים |
| `ARCHIVE_BUCKET` | `scripts/gtfs-archive.sh`, `scripts/naim-rt-request.sh` |
| `API_URL` | `scripts/check-production.sh` |
| `LOCK_DIR` | איפה `scripts/schedule.sh` שומר את המנעולים שלו |

## המעבר לשם

השרת וה-chart נמצאים ב-review, ועוד לא רץ שם כלום. הסדר חשוב, כי כל צעד קורא את מה שהקודם כתב:

1. **מריצים apply ל-[hasadna-iac#5](https://github.com/hasadna/hasadna-iac/pull/5)**: השרת עם
   ClickHouse, הסיסמאות ב-Vault, רשומת ה-DNS ובאקט הגיבוי.
2. **`strideLiteImage` ב-[hasadna-k8s#56](https://github.com/hasadna/hasadna-k8s/pull/56) מצביע על
   image שנבנה מה-`main` של הריפו הזה וכולל את
   [#95](https://github.com/NoamGaash/stride-lite/pull/95)**, וממזגים את #56. ‏`strideLite.enabled` הוא `false`, ולכן זה
   לא מפעיל כלום.
3. **`strideLite.enabled: true`**. ה-pod של ה-jobs מתקין את הסכמה, משחזר את הגיבוי הציבורי (כ-270
   GB), משלים את הפער מאז הגיבוי ומפרסם עותק לבאקט של הסדנה. אם הוא מוחלף באמצע, הוא ממשיך מהשלב
   האחרון שהסתיים.
4. **`API_URL=https://open-bus-api.hasadna.org.il scripts/check-production.sh` עובר.**
5. **הלקוחות עוברים לכתובת החדשה, והשרת ב-AWS נכבה ידנית.** עד אז הוא ממשיך להתעדכן מ-`main`.

## מה ידוע ומה לא

ידוע מהריפוים של הסדנה, שנקראו ב-22.12.2026 ומצוטטים בטבלה למעלה: איך שינויים מגיעים לשרתים
ול-cluster, איך ערכים וסודות מגיעים ל-chart, והמוסכמות לשרת DB, ל-SSH, לניטור ולדיסקים.

לא נמדד, ולכל היותר הערכה עד שירוץ שם:

- **כמה זמן לוקח השחזור.** הוא לא הורץ עם הגרסה הזו, ולא בשום מקום חוץ מ-AWS. שם הרצפה היא 35
  דקות, לפי דיסק `gp3` ב-125 MB לשנייה ([DEPLOYMENT.he.md](../../docs/DEPLOYMENT.he.md#יום-ראשון)). הדיסק של
  Kamatera ורוחב הפס שלו מ-`us-east-1` לא ידועים.
- **כמה זמן לוקח ה-backfill.** הגיבוי שפורסם נלקח ב-10.11.2026 (חותמת הזמן ב-manifest שלו, נקראה
  ב-24.12.2026), אז ה-backfill מכסה כל יום מאז. בשרת ב-AWS הוא רץ ב-337 שניות ליום, כלומר 45 ימים
  הם כארבע שעות שם.
- **כמה עולה השחזור.** כ-270 GB יוצאים מ-`us-east-1` של AWS לאינטרנט. במחיר הציבורי של AWS,
  ‏$0.09 ל-GB, זה כ-$24, פחות מה שנשאר מ-100 ה-GB בחודש ש-AWS לא מחייב עליהם. החיוב הולך לחשבון
  שמחזיק את הגיבוי שפורסם.
- **מי עוד מוריד את הגיבויים.** שני הבאקטים פתוחים לקריאה, כי כל מה שבהם הוא מידע ציבורי. לכן כל
  אחד יכול להוריד אותם, ובעל הבאקט משלם על התעבורה.
- **האם המשאבים ב-chart מספיקים.** ה-requests וה-limits של ה-API ושל ה-jobs הם ניחוש, שנכתב לפני
  שמשהו רץ ב-cluster.
- **לכמה זמן הדיסק מספיק.** 400 GB הם 372.5 GiB. היסטוריה מלאה הייתה כ-265 GiB ב-7.11.2026, והיא
  גדלה בכ-70 GiB בשנה ([DEPLOYMENT.he.md](../../docs/DEPLOYMENT.he.md#למה-350-gb)). זה כשנה וחצי. ‏
  `disk_sizes_gb` נמצא ב-`ignore_changes`, אז אחרי זה מגדילים את הדיסק ידנית ב-Kamatera.

מה שרק הסדנה יכולה לענות עליו:

- האם `172.16.1.16` פנויה ברשת הפנימית? הרשת היא `/23`, ולשרתי ה-rke2 יש כתובות ב-`172.16.0.x`
  ש-Kamatera נתנה (`docs/canal.md` ב-hasadna-iac: ‏controlplane1 הוא `172.16.0.17`). לא ידוע על שום
  דבר שמשתמש ב-`172.16.1.x`, וזה לא כמו לדעת שהיא פנויה.
- האם pods מגיעים ל-`172.16.1.16` מכתובת ב-`172.16.0.0/23`? ה-firewall והמשתמשים של ClickHouse
  מתירים את הטווח הזה. ‏`docs/canal.md` משאיר masquerade פעיל, מה שמרמז על הכתובת של השרת. אם pods יוצאים עם כתובת של רשת ה-pods, צריך להוסיף גם אותה לשניהם.
- האם דיסק הדאטא הוא `/dev/sdb`? כך נקראים דיסקי ה-Ceph של שרתי ה-rke2 (`rke2.tf`). אם לא, ההתקנה
  נעצרת בלי לפרמט כלום.
- האם מקובל להתקין את ClickHouse דרך `remote-exec` של Terraform?
- האם האימות של letsencrypt עובר דרך ה-proxy של Cloudflare, שהכתובת הזו צריכה בשביל ה-cache?
- מה מעדכן את ה-tag של ה-image: deploy key לריפו הזה, או Argo CD Image Updater?
- האם ingress-nginx רואה את הכתובת של הלקוח מאחורי ה-proxy של Cloudflare? לא נמצאה הגדרת real-ip
  ב-hasadna-k8s. בלעדיה רשימת החסימה של openbus ולוגי הבקשות רואים את הכתובות של Cloudflare.
