# One GTFS file in, its rows out as CSV, the header dropped.
#
# Some days' feeds break a field across lines with no quotes around it:
# stops.txt on 2026-11-28 and 2026-11-29 has
#
#   35135,6158,גבעת התחמושת (צפון)
#   גבעת התחמושת (צפון)
#   גבעת התחמושת (צפון)
#   ,רחוב: מסילת ברזל עיר: ירושלים ...,31.799130,35.231968,0,,6158
#
# A line with fewer fields than the header, outside quotes, is joined to the
# next one with the line break removed, until the row is whole. Inside quotes
# a line break is CSV's own and is kept. Each join is counted on stderr.
#
#   awk -v file=stops.txt -f ingest/gtfs-stitch.awk < stops.txt
{ sub(/\r$/, "") }
NR == 1 { want = split($0, header, ","); next }
{
  row = (row == "") ? $0 : row sep $0
  quotes = index(row, "\"") ? gsub(/"/, "\"", row) : 0
  if (quotes % 2 == 1) { sep = "\n"; next }
  if (split(row, fields, ",") < want) { sep = ""; joined++; next }
  print row
  row = ""
}
END {
  if (row != "") print row
  if (joined) printf "   %s: joined %d broken line(s)\n", file, joined > "/dev/stderr"
}
