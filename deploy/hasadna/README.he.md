# התשתית של הסדנה

שום דבר לא נפרס מהתיקייה הזו. הסדנה מריצה את הפרויקטים שלה משני ריפויים משלה, שבהם
המתחזקים שלה עוברים על כל שינוי:

| מה | איפה |
|---|---|
| שרת ה-ClickHouse (Kamatera, רשת פנימית בלבד), ההגדרות שלו ובאקט הגיבוי | [hasadna-iac](https://github.com/hasadna/hasadna-iac), `modules/openbus/stride_lite.tf` ([#5](https://github.com/hasadna/hasadna-iac/pull/5)) |
| ה-API, המיגרציות וה-ingest, כ-images ש-ArgoCD מסנכרן | [hasadna-k8s](https://github.com/hasadna/hasadna-k8s), `apps/openbus` |

ה-image נבנה מהריפו הזה ב-CI. עותקים של הקבצים האלה לא נשמרים כאן בכוונה, כי הם היו מתרחקים
ממה שהסדנה מריצה בפועל.

## מה רץ איפה

| | מריץ | למה כך |
|---|---|---|
| ה-Deployment ‏`stride-lite-api` | פקודת ברירת המחדל של ה-image, ה-API | בלי מצב, אז אפשר להחליף אותו בכל רגע |
| ה-Deployment ‏`stride-lite-jobs`, ‏`Recreate` | init container ‏`scripts/apply-all.sh`, ואחריו `scripts/schedule.sh` | כותב אחד בכל רגע: השרשרת מנפיקה מזהים כ-`max(id) + row_number()`, ושני כותבים במקביל נותנים מזהה אחד לשתי שורות. המיגרציות מסתיימות לפני שה-jobs מתחילים, ה-jobs חולקים את מנעולי ה-`flock` של pod אחד, ו-pod של גרסה חדשה מתחיל רק אחרי שהישן נעצר |

`scripts/schedule.sh` מריץ את הטעינה הראשונה פעם אחת (ניתנת להמשך, והמצב שלה ב-`FIRST_LOAD_STATE`,
שחייב לשרוד את ה-pod), catch-up כל שעה ו-GTFS כל יום.

## מה ה-image קורא

| משתנה | בשביל |
|---|---|
| `CH_URL`, `CH_USER`, `CH_PASSWORD`, `CH_DB` | ה-API (`api/src/ch.ts`) |
| `CH_CLIENT` | הסקריפטים, למשל `clickhouse client --host … --user … --password …` |
| `BACKUP_URL` | `scripts/first-load.sh` משחזר ממנו לתוך DB ריק |
| `ARCHIVE_BUCKET` | `scripts/gtfs-archive.sh`, `scripts/naim-rt-request.sh` |
| `API_URL` | `scripts/check-production.sh` |
| `FIRST_LOAD_STATE`, `LOCK_DIR` | המצב של `scripts/first-load.sh`, ואיפה `scripts/schedule.sh` שומר את המנעולים שלו |
