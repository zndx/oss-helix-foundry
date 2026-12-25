// Package pgdialect runs Foundry's MySQL statements on Postgres.
//
// The store and the directory still write MySQL (NOW(6), "?", INSERT IGNORE,
// ON DUPLICATE KEY UPDATE, JSON_EXTRACT, UNHEX(SHA2(...))). Hosted Helix keeps
// that SQL and the goose files. A lab database whose schema came from dbmate
// is Postgres, so the driver rewrites each statement before pgx sees it.
//
// Identity hashes match the baseline's generated columns:
// decode(md5(coalesce(arg::text,”) || E'\x1f' || ...), 'hex'), not
// SHA2(JSON_ARRAY(...)). Other SHA2 calls use pgcrypto's digest.
//
// ON DUPLICATE KEY UPDATE that only assigns a column to itself becomes
// ON CONFLICT DO NOTHING, which covers every unique index. Any other update
// needs a conflict target. The driver adds the primary key when the INSERT
// writes every one of its columns, otherwise the one unique index those
// columns cover. Two indexes that both qualify and neither is that primary
// key is not guessed: the statement is left without a target and Postgres
// rejects it.
//
// Not rewritten, so a statement that uses one fails on Postgres: FIELD,
// JSON_OBJECT, JSON_CONTAINS, GROUP_CONCAT, a CONV that is not the first
// eight hex digits of a SHA-256, and LIMIT offset, count.
package pgdialect

import (
	"fmt"
	"strconv"
	"strings"
	"unicode"
)

// IsPostgresDSN reports whether dsn is a Postgres URL the lab store opens.
func IsPostgresDSN(dsn string) bool {
	s := strings.ToLower(strings.TrimSpace(dsn))
	return strings.HasPrefix(s, "postgres://") || strings.HasPrefix(s, "postgresql://")
}

// Rewrite turns one MySQL statement into SQL Postgres accepts. Placeholders
// become $1, $2, ... in the order they appear outside strings and comments.
func Rewrite(query string) string {
	q := dropIndexHints(query)
	q = liftAggregateLock(q)
	q = dropFromDual(q)
	q, ignored := dropInsertIgnore(q)
	q = rewriteDuplicateKey(q)
	if ignored && !containsFold(q, "ON CONFLICT") {
		q = strings.TrimRight(q, " \t\r\n") + " ON CONFLICT DO NOTHING"
	}
	q = rewriteNullSafe(q)
	q = rewriteDeleteJoin(q)
	q = rewriteDeleteOrdered(q)
	q = rewriteUpdateJoin(q)
	q = rewriteBooleanSums(q)
	return (&parser{s: q}).run()
}

// rewriteBooleanSums turns MySQL's SUM of a condition into a number.
// Postgres has no sum(boolean). SUM(usd_micros) and SUM(CASE ...) stay.
func rewriteBooleanSums(s string) string {
	var b strings.Builder
	b.Grow(len(s))
	i := 0
	for i < len(s) {
		if advance, ok := copyLiteral(&b, s, i); ok {
			i = advance
			continue
		}
		if _, next, ok := keywordAt(s, i, "sum"); ok {
			j := skipSpace(s, next)
			if j < len(s) && s[j] == '(' {
				if end := matchParen(s, j); end >= 0 {
					inner := rewriteBooleanSums(s[j+1 : end])
					if booleanSum(inner) {
						b.WriteString("SUM(CASE WHEN ")
						b.WriteString(inner)
						b.WriteString(" THEN 1 ELSE 0 END)")
						i = end + 1
						continue
					}
					b.WriteString("SUM(")
					b.WriteString(inner)
					b.WriteByte(')')
					i = end + 1
					continue
				}
			}
		}
		b.WriteByte(s[i])
		i++
	}
	return b.String()
}

func booleanSum(inner string) bool {
	trimmed := strings.TrimSpace(inner)
	if trimmed == "" {
		return false
	}
	upper := strings.ToUpper(trimmed)
	if strings.HasPrefix(upper, "CASE") || strings.HasPrefix(upper, "IF(") || strings.HasPrefix(upper, "IF ") {
		return false
	}
	if trimmed[0] == '(' {
		if end := matchParen(trimmed, 0); end == len(trimmed)-1 {
			return booleanSum(trimmed[1:end])
		}
	}
	return hasBooleanOp(trimmed)
}

func hasBooleanOp(s string) bool {
	depth := 0
	for i := 0; i < len(s); {
		if next, ok := skipSQLString(s, i); ok {
			i = next
			continue
		}
		switch s[i] {
		case '(':
			depth++
			i++
			continue
		case ')':
			if depth > 0 {
				depth--
			}
			i++
			continue
		}
		if depth == 0 && booleanOpAt(s, i) {
			return true
		}
		i++
	}
	return false
}

func booleanOpAt(s string, i int) bool {
	switch s[i] {
	case '=', '<', '>', '!':
		return true
	}
	for _, word := range []string{"is", "in", "like", "and", "or", "not", "between", "regexp", "rlike"} {
		if _, _, ok := keywordAt(s, i, word); ok {
			return true
		}
	}
	return false
}

func skipSQLString(s string, i int) (int, bool) {
	if i >= len(s) {
		return i, false
	}
	q := s[i]
	if q != '\'' && q != '"' && q != '`' {
		return i, false
	}
	i++
	for i < len(s) {
		if s[i] == '\\' && q != '`' && i+1 < len(s) {
			i += 2
			continue
		}
		if s[i] == q {
			if q == '\'' && i+1 < len(s) && s[i+1] == '\'' {
				i += 2
				continue
			}
			return i + 1, true
		}
		i++
	}
	return len(s), true
}

// InsertSpec is the table and column list of the statement's INSERT, when
// it has both. The driver uses them to choose an ON CONFLICT target.
func InsertSpec(query string) (table string, cols []string, ok bool) {
	s := query
	lower := strings.ToLower(s)
	at := strings.Index(lower, "insert")
	if at < 0 {
		return "", nil, false
	}
	rest := strings.TrimSpace(s[at+len("insert"):])
	low := strings.ToLower(rest)
	if !strings.HasPrefix(low, "into") {
		return "", nil, false
	}
	rest = strings.TrimSpace(rest[len("into"):])
	name, rest, ok := takeIdent(rest)
	if !ok {
		return "", nil, false
	}
	rest = strings.TrimSpace(rest)
	if !strings.HasPrefix(rest, "(") {
		return "", nil, false
	}
	end := matchParen(rest, 0)
	if end < 0 {
		return "", nil, false
	}
	for _, part := range splitArgs(rest[1:end]) {
		col, _, ok := takeIdent(strings.TrimSpace(part))
		if !ok {
			return "", nil, false
		}
		cols = append(cols, col)
	}
	if len(cols) == 0 {
		return "", nil, false
	}
	return name, cols, true
}

// WithConflictTarget sets the column list on the first ON CONFLICT DO UPDATE
// that names none. cols empty leaves query unchanged.
func WithConflictTarget(query string, cols []string) string {
	if len(cols) == 0 {
		return query
	}
	const mark = "ON CONFLICT DO UPDATE"
	at := strings.Index(query, mark)
	if at < 0 {
		return query
	}
	return query[:at] + "ON CONFLICT (" + strings.Join(cols, ", ") + ") DO UPDATE" + query[at+len(mark):]
}

// liftAggregateLock moves FOR UPDATE under an aggregate. Postgres rejects
// FOR UPDATE on MAX/COUNT; locking the rows in a subquery and aggregating
// outside is the same lock.
func liftAggregateLock(q string) string {
	trimmed := strings.TrimSpace(q)
	upper := strings.ToUpper(trimmed)
	lock := ""
	for _, suffix := range []string{"FOR UPDATE SKIP LOCKED", "FOR UPDATE"} {
		if strings.HasSuffix(upper, suffix) {
			lock = trimmed[len(trimmed)-len(suffix):]
			trimmed = strings.TrimSpace(trimmed[:len(trimmed)-len(suffix)])
			break
		}
	}
	if lock == "" {
		return q
	}
	from := strings.Index(strings.ToUpper(trimmed), " FROM ")
	if from < 0 || !strings.HasPrefix(strings.ToUpper(strings.TrimSpace(trimmed)), "SELECT") {
		return q
	}
	list := strings.ToUpper(trimmed[:from])
	if !strings.Contains(list, "MAX(") && !strings.Contains(list, "MIN(") && !strings.Contains(list, "SUM(") && !strings.Contains(list, "COUNT(") && !strings.Contains(list, "AVG(") {
		return q
	}
	selectList := strings.TrimSpace(trimmed[len("SELECT"):from])
	rest := strings.TrimSpace(trimmed[from+len(" FROM "):])
	return "SELECT " + selectList + " FROM (SELECT * FROM " + rest + " " + lock + ") AS foundry_locked"
}

func dropIndexHints(s string) string {
	var b strings.Builder
	b.Grow(len(s))
	i := 0
	for i < len(s) {
		if advance, ok := copyLiteral(&b, s, i); ok {
			i = advance
			continue
		}
		if _, next, ok := keywordAt(s, i, "force"); ok && indexHint(s, next) {
			dropLastSpace(&b)
			i = skipIndexHint(s, next)
			continue
		}
		if _, next, ok := keywordAt(s, i, "use"); ok && indexHint(s, next) {
			dropLastSpace(&b)
			i = skipIndexHint(s, next)
			continue
		}
		b.WriteByte(s[i])
		i++
	}
	return b.String()
}

func indexHint(s string, i int) bool {
	i = skipSpace(s, i)
	_, next, ok := keywordAt(s, i, "index")
	return ok && next <= len(s)
}

func skipIndexHint(s string, i int) int {
	i = skipSpace(s, i)
	_, i, _ = keywordAt(s, i, "index")
	i = skipSpace(s, i)
	if i < len(s) && s[i] == '(' {
		if end := matchParen(s, i); end >= 0 {
			return end + 1
		}
	}
	return i
}

func dropFromDual(s string) string {
	var b strings.Builder
	b.Grow(len(s))
	depth := 0
	i := 0
	for i < len(s) {
		if advance, ok := copyLiteral(&b, s, i); ok {
			i = advance
			continue
		}
		switch s[i] {
		case '(':
			depth++
		case ')':
			if depth > 0 {
				depth--
			}
		}
		if depth == 0 {
			if _, next, ok := keywordAt(s, i, "from"); ok {
				j := skipSpace(s, next)
				if _, after, ok := keywordAt(s, j, "dual"); ok {
					dropLastSpace(&b)
					i = after
					continue
				}
			}
		}
		b.WriteByte(s[i])
		i++
	}
	return b.String()
}

// dropInsertIgnore removes a top-level INSERT IGNORE and reports that it did,
// so the caller can add ON CONFLICT DO NOTHING.
func dropInsertIgnore(s string) (string, bool) {
	var b strings.Builder
	b.Grow(len(s))
	depth := 0
	removed := false
	i := 0
	for i < len(s) {
		if advance, ok := copyLiteral(&b, s, i); ok {
			i = advance
			continue
		}
		switch s[i] {
		case '(':
			depth++
		case ')':
			if depth > 0 {
				depth--
			}
		}
		if depth == 0 {
			if _, next, ok := keywordAt(s, i, "insert"); ok {
				j := skipSpace(s, next)
				if _, after, ok := keywordAt(s, j, "ignore"); ok {
					b.WriteString(s[i:next])
					i = after
					removed = true
					continue
				}
			}
		}
		b.WriteByte(s[i])
		i++
	}
	return b.String(), removed
}

func rewriteDuplicateKey(s string) string {
	var b strings.Builder
	b.Grow(len(s))
	depth := 0
	i := 0
	for i < len(s) {
		if advance, ok := copyLiteral(&b, s, i); ok {
			i = advance
			continue
		}
		switch s[i] {
		case '(':
			depth++
		case ')':
			if depth > 0 {
				depth--
			}
		}
		if depth == 0 {
			if end, ok := duplicateKeyAt(s, i); ok {
				set := replaceValuesFunc(strings.TrimSpace(s[end:]))
				if noOpSet(set) {
					b.WriteString("ON CONFLICT DO NOTHING")
				} else {
					// A bare column on the right of ON CONFLICT DO UPDATE is
					// both the existing row and EXCLUDED. Qualify it with the
					// inserted table, which is the existing row in MySQL.
					if table, _, ok := InsertSpec(b.String()); ok {
						set = qualifyConflictRHS(table, set)
					}
					b.WriteString("ON CONFLICT DO UPDATE SET ")
					b.WriteString(set)
				}
				return b.String()
			}
		}
		b.WriteByte(s[i])
		i++
	}
	return b.String()
}

// duplicateKeyAt reports the index just after ON DUPLICATE KEY UPDATE when
// those words start at i.
func duplicateKeyAt(s string, i int) (int, bool) {
	words := []string{"on", "duplicate", "key", "update"}
	j := i
	for n, word := range words {
		if n > 0 {
			if j >= len(s) || !unicode.IsSpace(rune(s[j])) {
				return 0, false
			}
			j = skipSpace(s, j)
		}
		_, next, ok := keywordAt(s, j, word)
		if !ok {
			return 0, false
		}
		j = next
	}
	return j, true
}

func replaceValuesFunc(set string) string {
	var b strings.Builder
	i := 0
	for i < len(set) {
		if advance, ok := copyLiteral(&b, set, i); ok {
			i = advance
			continue
		}
		if _, next, ok := keywordAt(set, i, "values"); ok {
			j := skipSpace(set, next)
			if j < len(set) && set[j] == '(' {
				if end := matchParen(set, j); end >= 0 {
					inner := strings.TrimSpace(set[j+1 : end])
					if col, rest, ok := takeIdent(inner); ok && strings.TrimSpace(rest) == "" {
						b.WriteString("EXCLUDED.")
						b.WriteString(col)
						i = end + 1
						continue
					}
				}
			}
		}
		b.WriteByte(set[i])
		i++
	}
	return b.String()
}

func noOpSet(set string) bool {
	set = stripComments(set)
	parts := splitArgs(set)
	if len(parts) == 0 {
		return false
	}
	for _, part := range parts {
		left, right, ok := strings.Cut(part, "=")
		if !ok {
			return false
		}
		a, _, oka := takeIdent(strings.TrimSpace(left))
		b, rest, okb := takeIdent(strings.TrimSpace(right))
		if !oka || !okb || !strings.EqualFold(a, b) || strings.TrimSpace(rest) != "" {
			return false
		}
	}
	return true
}

func stripComments(s string) string {
	var b strings.Builder
	i := 0
	for i < len(s) {
		if i+1 < len(s) && s[i] == '-' && s[i+1] == '-' {
			for i < len(s) && s[i] != '\n' {
				i++
			}
			continue
		}
		if i+1 < len(s) && s[i] == '/' && s[i+1] == '*' {
			i += 2
			for i+1 < len(s) && !(s[i] == '*' && s[i+1] == '/') {
				i++
			}
			if i+1 < len(s) {
				i += 2
			}
			continue
		}
		b.WriteByte(s[i])
		i++
	}
	return b.String()
}

type parser struct {
	s string
	i int
	b strings.Builder
	n int
}

func (p *parser) run() string {
	p.b.Grow(len(p.s))
	for p.i < len(p.s) {
		if p.copyLiteral() {
			continue
		}
		if p.s[p.i] == '?' {
			p.n++
			fmt.Fprintf(&p.b, "$%d", p.n)
			p.i++
			continue
		}
		if p.s[p.i] == '`' {
			p.copyBacktick()
			continue
		}
		if isIdentStart(p.s[p.i]) {
			p.ident()
			continue
		}
		p.b.WriteByte(p.s[p.i])
		p.i++
	}
	return p.b.String()
}

func (p *parser) copyLiteral() bool {
	advance, ok := copyLiteral(&p.b, p.s, p.i)
	if ok {
		p.i = advance
	}
	return ok
}

func (p *parser) copyBacktick() {
	p.i++ // opening
	start := p.i
	for p.i < len(p.s) && p.s[p.i] != '`' {
		p.i++
	}
	p.b.WriteByte('"')
	p.b.WriteString(p.s[start:p.i])
	p.b.WriteByte('"')
	if p.i < len(p.s) {
		p.i++ // closing
	}
}

func (p *parser) ident() {
	start := p.i
	p.i++
	for p.i < len(p.s) && isIdentCont(p.s[p.i]) {
		p.i++
	}
	word := p.s[start:p.i]
	if p.i < len(p.s) && p.s[p.i] == '(' && knownCall(word) {
		p.call(word)
		return
	}
	if strings.EqualFold(word, "interval") && p.interval() {
		return
	}
	p.b.WriteString(word)
}

func knownCall(word string) bool {
	switch strings.ToLower(word) {
	case "now", "utc_timestamp", "ifnull", "if", "json_extract", "json_unquote",
		"json_quote", "json_remove", "cast", "unhex", "date", "date_format", "minute", "conv":
		return true
	default:
		return false
	}
}

func (p *parser) call(name string) {
	end := matchParen(p.s, p.i)
	if end < 0 {
		p.b.WriteString(name)
		return
	}
	body := p.s[p.i+1 : end]
	p.i = end + 1
	switch strings.ToLower(name) {
	case "now", "utc_timestamp":
		p.b.WriteString("clock_timestamp()")
	case "ifnull":
		args := splitArgs(body)
		p.b.WriteString("COALESCE(")
		p.writeArgs(args)
		p.b.WriteByte(')')
	case "if":
		args := splitArgs(body)
		if len(args) != 3 {
			p.writeRawCall(name, body)
			return
		}
		p.b.WriteString("CASE WHEN ")
		p.writeFragment(args[0])
		p.b.WriteString(" THEN ")
		p.writeFragment(args[1])
		p.b.WriteString(" ELSE ")
		p.writeFragment(args[2])
		p.b.WriteString(" END")
	case "json_unquote":
		p.jsonUnquote(body)
	case "json_extract":
		p.jsonExtract(body, false)
	case "json_remove":
		p.jsonRemove(body)
	case "json_quote":
		args := splitArgs(body)
		if len(args) != 1 {
			p.writeRawCall(name, body)
			return
		}
		p.b.WriteString("to_jsonb(")
		p.writeFragment(args[0])
		p.b.WriteString(")::text")
	case "cast":
		p.cast(body)
	case "unhex":
		p.unhex(body)
	case "date":
		args := splitArgs(body)
		if len(args) != 1 {
			p.writeRawCall(name, body)
			return
		}
		p.b.WriteByte('(')
		p.writeFragment(args[0])
		p.b.WriteString(")::date")
	case "date_format":
		p.dateFormat(body)
	case "minute":
		p.minute(body)
	case "conv":
		p.conv(body)
	default:
		p.writeRawCall(name, body)
	}
}

func (p *parser) writeArgs(args []string) {
	for i, arg := range args {
		if i > 0 {
			p.b.WriteString(", ")
		}
		p.writeFragment(arg)
	}
}

func (p *parser) writeRawCall(name, body string) {
	p.b.WriteString(name)
	p.b.WriteByte('(')
	p.writeFragment(body)
	p.b.WriteByte(')')
}

func (p *parser) writeFragment(s string) {
	p.b.WriteString(p.fragment(s))
}

func (p *parser) jsonUnquote(body string) {
	args := splitArgs(body)
	if len(args) == 1 {
		if expr, path, ok := jsonExtractOf(args[0]); ok {
			if pg, ok := pgPath(path); ok {
				p.b.WriteByte('(')
				p.writeFragment(expr)
				p.b.WriteString(")#>>'" + pg + "'")
				return
			}
		}
	}
	p.writeRawCall("json_unquote", body)
}

func (p *parser) jsonRemove(body string) {
	args := splitArgs(body)
	if len(args) < 2 {
		p.writeRawCall("json_remove", body)
		return
	}
	expr := p.fragment(args[0])
	for _, path := range args[1:] {
		pg, ok := pgPath(path)
		if !ok {
			p.writeRawCall("json_remove", body)
			return
		}
		expr = "(" + expr + " #- '" + pg + "')"
	}
	p.b.WriteString(expr)
}

func (p *parser) fragment(s string) string {
	sub := &parser{s: s, n: p.n}
	sub.run()
	p.n = sub.n
	return sub.b.String()
}

func (p *parser) jsonExtract(body string, text bool) {
	args := splitArgs(body)
	if len(args) != 2 {
		p.writeRawCall("json_extract", body)
		return
	}
	pg, ok := pgPath(args[1])
	if !ok {
		p.writeRawCall("json_extract", body)
		return
	}
	op := "#>"
	if text {
		op = "#>>"
	}
	p.b.WriteByte('(')
	p.writeFragment(args[0])
	p.b.WriteString(")" + op + "'" + pg + "'")
}

func (p *parser) cast(body string) {
	expr, typ, ok := splitAs(body)
	if !ok {
		p.writeRawCall("cast", body)
		return
	}
	mapped, kind := mapCastType(typ)
	if kind == "int" {
		if inner, path, ok := jsonExtractOf(expr); ok {
			if pg, ok := pgPath(path); ok {
				p.b.WriteString("((")
				p.writeFragment(inner)
				p.b.WriteString(")#>>'" + pg + "')::bigint")
				return
			}
		}
	}
	p.b.WriteString("CAST(")
	p.writeFragment(expr)
	p.b.WriteString(" AS " + mapped + ")")
}

// conv rewrites CONV(LEFT(SHA2(expr, 256), 8), 16, 10): the first four
// bytes of SHA-256(expr) as an unsigned integer, which is how a re-check
// sample is chosen. CHAR(n) inside expr is a character, not a type.
// Any other CONV is left as written.
// dateFormat rewrites DATE_FORMAT(expr, '%Y-%m-%d %H') to UTC wall time.
// The store reads that string as an hour in UTC. An unknown pattern is
// left as written.
func (p *parser) dateFormat(body string) {
	args := splitArgs(body)
	if len(args) != 2 {
		p.writeRawCall("date_format", body)
		return
	}
	format, ok := mysqlDateFormat(args[1])
	if !ok {
		p.writeRawCall("date_format", body)
		return
	}
	p.b.WriteString("to_char((")
	p.writeFragment(args[0])
	p.b.WriteString(") AT TIME ZONE 'UTC', '" + format + "')")
}

func mysqlDateFormat(lit string) (string, bool) {
	lit = strings.TrimSpace(lit)
	if len(lit) < 2 || lit[0] != '\'' || lit[len(lit)-1] != '\'' {
		return "", false
	}
	raw := lit[1 : len(lit)-1]
	var b strings.Builder
	for i := 0; i < len(raw); i++ {
		if raw[i] != '%' {
			if raw[i] == '\'' {
				return "", false
			}
			b.WriteByte(raw[i])
			continue
		}
		if i+1 >= len(raw) {
			return "", false
		}
		i++
		switch raw[i] {
		case 'Y':
			b.WriteString("YYYY")
		case 'm':
			b.WriteString("MM")
		case 'd':
			b.WriteString("DD")
		case 'H':
			b.WriteString("HH24")
		case '%':
			b.WriteByte('%')
		default:
			return "", false
		}
	}
	return b.String(), true
}

// minute is MINUTE(expr), 0 to 59 of the UTC clock. FLOOR of it is the
// quarter hour the run stats group by.
func (p *parser) minute(body string) {
	args := splitArgs(body)
	if len(args) != 1 {
		p.writeRawCall("minute", body)
		return
	}
	p.b.WriteString("EXTRACT(MINUTE FROM (")
	p.writeFragment(args[0])
	p.b.WriteString(") AT TIME ZONE 'UTC')")
}

func (p *parser) conv(body string) {
	args := splitArgs(body)
	if len(args) != 3 || strings.TrimSpace(args[1]) != "16" || strings.TrimSpace(args[2]) != "10" {
		p.writeRawCall("conv", body)
		return
	}
	hashed, ok := leftHexOf(args[0])
	if !ok {
		p.writeRawCall("conv", body)
		return
	}
	expr, ok := sha256Of(hashed)
	if !ok {
		p.writeRawCall("conv", body)
		return
	}
	p.b.WriteString("(SELECT (get_byte(h, 0)::bigint << 24) + (get_byte(h, 1)::bigint << 16) + (get_byte(h, 2)::bigint << 8) + get_byte(h, 3)::bigint FROM (SELECT digest(convert_to((")
	p.writeFragment(rewriteCharCalls(expr))
	p.b.WriteString("), 'UTF8'), 'sha256') AS h) foundry_hash)")
}

// rewriteCharCalls turns CHAR(n) used as a character into chr(n). A column
// type such as CHAR(26) is not a call this walks: the caller passes one
// expression, and a type name there is still only rewritten when the
// parentheses hold a single integer.
func rewriteCharCalls(s string) string {
	var b strings.Builder
	i := 0
	for i < len(s) {
		if next, ok := skipSQLString(s, i); ok {
			b.WriteString(s[i:next])
			i = next
			continue
		}
		if _, next, ok := keywordAt(s, i, "char"); ok {
			j := skipSpace(s, next)
			if j < len(s) && s[j] == '(' {
				if end := matchParen(s, j); end >= 0 {
					inner := strings.TrimSpace(s[j+1 : end])
					n, err := strconv.Atoi(inner)
					if err == nil && n >= 0 && n <= 0x10FFFF {
						fmt.Fprintf(&b, "chr(%d)", n)
						i = end + 1
						continue
					}
				}
			}
		}
		b.WriteByte(s[i])
		i++
	}
	return b.String()
}

func leftHexOf(expr string) (string, bool) {
	body, ok := called(expr, "left")
	if !ok {
		return "", false
	}
	args := splitArgs(body)
	if len(args) != 2 || strings.TrimSpace(args[1]) != "8" {
		return "", false
	}
	return strings.TrimSpace(args[0]), true
}

func (p *parser) unhex(body string) {
	args := splitArgs(body)
	if len(args) != 1 {
		p.writeRawCall("unhex", body)
		return
	}
	if inner, ok := sha256Of(args[0]); ok {
		if list, ok := jsonArrayOf(inner); ok {
			p.b.WriteString("decode(md5(")
			for i, arg := range list {
				if i > 0 {
					p.b.WriteString(" || E'\\x1f' || ")
				}
				p.b.WriteString("coalesce((")
				p.writeFragment(arg)
				p.b.WriteString(")::text, '')")
			}
			p.b.WriteString("), 'hex')")
			return
		}
		p.b.WriteString("digest((")
		p.writeFragment(inner)
		p.b.WriteString(")::text, 'sha256')")
		return
	}
	p.b.WriteString("decode(")
	p.writeFragment(args[0])
	p.b.WriteString(", 'hex')")
}

// interval rewrites INTERVAL <n|?> <unit> and reports whether it did.
// The word INTERVAL is not yet written. p.i is just after it.
func (p *parser) interval() bool {
	j := skipSpace(p.s, p.i)
	ph := false
	var num string
	if j < len(p.s) && p.s[j] == '?' {
		ph = true
		j++
	} else if j < len(p.s) && p.s[j] >= '0' && p.s[j] <= '9' {
		k := j
		for k < len(p.s) && p.s[k] >= '0' && p.s[k] <= '9' {
			k++
		}
		num = p.s[j:k]
		j = k
	} else {
		return false
	}
	j = skipSpace(p.s, j)
	unitStart := j
	for j < len(p.s) && isIdentCont(p.s[j]) {
		j++
	}
	unit, ok := intervalUnit(p.s[unitStart:j])
	if !ok {
		return false
	}
	p.i = j
	if ph {
		p.n++
		fmt.Fprintf(&p.b, "($%d * INTERVAL '1 %s')", p.n, unit)
		return true
	}
	fmt.Fprintf(&p.b, "INTERVAL '%s %s'", num, unit)
	return true
}

func intervalUnit(word string) (string, bool) {
	switch strings.ToLower(word) {
	case "microsecond", "second", "minute", "hour", "day", "week", "month", "year":
		return strings.ToLower(word), true
	default:
		return "", false
	}
}

func jsonExtractOf(expr string) (inner, path string, ok bool) {
	body, ok := called(expr, "json_extract")
	if !ok {
		return "", "", false
	}
	args := splitArgs(body)
	if len(args) != 2 {
		return "", "", false
	}
	return args[0], args[1], true
}

func sha256Of(expr string) (string, bool) {
	body, ok := called(expr, "sha2")
	if !ok {
		return "", false
	}
	args := splitArgs(body)
	if len(args) != 2 || strings.TrimSpace(args[1]) != "256" {
		return "", false
	}
	return args[0], true
}

func jsonArrayOf(expr string) ([]string, bool) {
	expr = strings.TrimSpace(expr)
	if body, ok := called(expr, "cast"); ok {
		inner, typ, ok := splitAs(body)
		if !ok || !isTextType(typ) {
			return nil, false
		}
		expr = inner
	}
	body, ok := called(expr, "json_array")
	if !ok {
		return nil, false
	}
	return splitArgs(body), true
}

func called(expr, name string) (string, bool) {
	expr = strings.TrimSpace(expr)
	if len(expr) < len(name)+2 || !strings.EqualFold(expr[:len(name)], name) {
		return "", false
	}
	rest := strings.TrimSpace(expr[len(name):])
	if len(rest) < 2 || rest[0] != '(' {
		return "", false
	}
	end := matchParen(rest, 0)
	if end != len(rest)-1 {
		return "", false
	}
	return rest[1:end], true
}

func splitAs(body string) (expr, typ string, ok bool) {
	depth := 0
	inStr := false
	for i := 0; i < len(body); i++ {
		c := body[i]
		if inStr {
			if c == '\\' && i+1 < len(body) {
				i++
				continue
			}
			if c == '\'' {
				if i+1 < len(body) && body[i+1] == '\'' {
					i++
					continue
				}
				inStr = false
			}
			continue
		}
		switch c {
		case '\'':
			inStr = true
		case '(':
			depth++
		case ')':
			if depth > 0 {
				depth--
			}
		}
		if depth == 0 && hasWordAt(body, i, "as") {
			return strings.TrimSpace(body[:i]), strings.TrimSpace(body[i+2:]), true
		}
	}
	return "", "", false
}

func mapCastType(typ string) (string, string) {
	t := strings.ToLower(strings.TrimSpace(typ))
	switch t {
	case "json":
		return "jsonb", "json"
	case "signed", "unsigned", "signed integer":
		return "bigint", "int"
	case "char", "character", "varchar", "text", "character varying":
		return "text", "text"
	case "date":
		return "date", "date"
	case "datetime", "timestamp":
		return "timestamptz", "time"
	default:
		return typ, ""
	}
}

func isTextType(typ string) bool {
	switch strings.ToLower(strings.TrimSpace(typ)) {
	case "char", "character", "varchar", "text", "character varying":
		return true
	default:
		return false
	}
}

// pgPath turns a MySQL '$.a.b' literal into a Postgres '{a,b}' path.
// Wildcards and indexes are left untranslated.
func pgPath(lit string) (string, bool) {
	lit = strings.TrimSpace(lit)
	if len(lit) < 2 || lit[0] != '\'' || lit[len(lit)-1] != '\'' {
		return "", false
	}
	raw := lit[1 : len(lit)-1]
	if !strings.HasPrefix(raw, "$.") {
		return "", false
	}
	raw = raw[2:]
	if raw == "" || strings.ContainsAny(raw, "[]*\"'\\") {
		return "", false
	}
	parts := strings.Split(raw, ".")
	for _, part := range parts {
		if part == "" {
			return "", false
		}
		for _, r := range part {
			if !unicode.IsLetter(r) && !unicode.IsDigit(r) && r != '_' {
				return "", false
			}
		}
	}
	return "{" + strings.Join(parts, ",") + "}", true
}

func splitArgs(body string) []string {
	var args []string
	depth := 0
	inStr := false
	start := 0
	for i := 0; i < len(body); i++ {
		c := body[i]
		if inStr {
			if c == '\\' && i+1 < len(body) {
				i++
				continue
			}
			if c == '\'' {
				if i+1 < len(body) && body[i+1] == '\'' {
					i++
					continue
				}
				inStr = false
			}
			continue
		}
		switch c {
		case '\'':
			inStr = true
		case '(':
			depth++
		case ')':
			if depth > 0 {
				depth--
			}
		case ',':
			if depth == 0 {
				args = append(args, strings.TrimSpace(body[start:i]))
				start = i + 1
			}
		}
	}
	if strings.TrimSpace(body[start:]) != "" || len(args) > 0 {
		args = append(args, strings.TrimSpace(body[start:]))
	}
	return args
}

func matchParen(s string, open int) int {
	if open >= len(s) || s[open] != '(' {
		return -1
	}
	depth := 0
	inStr := false
	for i := open; i < len(s); i++ {
		c := s[i]
		if inStr {
			if c == '\\' && i+1 < len(s) {
				i++
				continue
			}
			if c == '\'' {
				if i+1 < len(s) && s[i+1] == '\'' {
					i++
					continue
				}
				inStr = false
			}
			continue
		}
		switch c {
		case '\'':
			inStr = true
		case '(':
			depth++
		case ')':
			depth--
			if depth == 0 {
				return i
			}
		}
	}
	return -1
}

// copyLiteral copies a string or comment starting at i and reports how far
// it got. ok is false when s[i] is not one.
func copyLiteral(b *strings.Builder, s string, i int) (int, bool) {
	if i >= len(s) {
		return i, false
	}
	if s[i] == '\'' {
		b.WriteByte('\'')
		i++
		for i < len(s) {
			if s[i] == '\\' && i+1 < len(s) {
				b.WriteByte(s[i])
				b.WriteByte(s[i+1])
				i += 2
				continue
			}
			b.WriteByte(s[i])
			if s[i] == '\'' {
				if i+1 < len(s) && s[i+1] == '\'' {
					b.WriteByte(s[i+1])
					i += 2
					continue
				}
				return i + 1, true
			}
			i++
		}
		return i, true
	}
	if i+1 < len(s) && s[i] == '-' && s[i+1] == '-' {
		for i < len(s) && s[i] != '\n' {
			b.WriteByte(s[i])
			i++
		}
		return i, true
	}
	if i+1 < len(s) && s[i] == '/' && s[i+1] == '*' {
		b.WriteString("/*")
		i += 2
		for i+1 < len(s) && !(s[i] == '*' && s[i+1] == '/') {
			b.WriteByte(s[i])
			i++
		}
		if i+1 < len(s) {
			b.WriteString("*/")
			i += 2
		}
		return i, true
	}
	return i, false
}

func keywordAt(s string, i int, word string) (string, int, bool) {
	if i > 0 && isIdentCont(s[i-1]) {
		return "", 0, false
	}
	if i+len(word) > len(s) || !strings.EqualFold(s[i:i+len(word)], word) {
		return "", 0, false
	}
	if i+len(word) < len(s) && isIdentCont(s[i+len(word)]) {
		return "", 0, false
	}
	return s[i : i+len(word)], i + len(word), true
}

func hasWordAt(s string, i int, word string) bool {
	_, _, ok := keywordAt(s, i, word)
	return ok
}

func takeIdent(s string) (string, string, bool) {
	s = strings.TrimSpace(s)
	if s == "" {
		return "", "", false
	}
	if s[0] == '`' || s[0] == '"' {
		q := s[0]
		end := strings.IndexByte(s[1:], q)
		if end < 0 {
			return "", "", false
		}
		return s[1 : 1+end], s[2+end:], true
	}
	if !isIdentStart(s[0]) {
		return "", "", false
	}
	i := 1
	for i < len(s) && isIdentCont(s[i]) {
		i++
	}
	return s[:i], s[i:], true
}

func skipSpace(s string, i int) int {
	for i < len(s) && unicode.IsSpace(rune(s[i])) {
		i++
	}
	return i
}

func isIdentStart(c byte) bool {
	return c == '_' || (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z')
}

func isIdentCont(c byte) bool {
	return isIdentStart(c) || (c >= '0' && c <= '9')
}

func containsFold(s, sub string) bool {
	return strings.Contains(strings.ToUpper(s), strings.ToUpper(sub))
}

// rewriteNullSafe turns MySQL's NULL-safe <=> into IS NOT DISTINCT FROM.
// The operands it wraps are one value each: an ident (dotted), a call, a
// parenthesized expression, a string, a number, or a placeholder.
func rewriteNullSafe(s string) string {
	var b strings.Builder
	b.Grow(len(s) + 32)
	i := 0
	for i < len(s) {
		if advance, ok := copyLiteral(&b, s, i); ok {
			i = advance
			continue
		}
		if i+3 <= len(s) && s[i:i+3] == "<=>" {
			left, okL := operandBefore(s, i)
			_, end, okR := operandAfter(s, i+3)
			if okL && okR && left < i {
				cur := b.String()
				cut := len(cur) - (i - left)
				if cut >= 0 && cut <= len(cur) {
					b.Reset()
					b.WriteString(cur[:cut])
					b.WriteString("(" + strings.TrimSpace(s[left:i]) + ") IS NOT DISTINCT FROM (" + strings.TrimSpace(s[i+3:end]) + ")")
					i = end
					continue
				}
			}
		}
		b.WriteByte(s[i])
		i++
	}
	return b.String()
}

func operandBefore(s string, op int) (int, bool) {
	j := op
	for j > 0 && unicode.IsSpace(rune(s[j-1])) {
		j--
	}
	if j == 0 {
		return 0, false
	}
	return takeBack(s, j)
}

func takeBack(s string, end int) (int, bool) {
	c := s[end-1]
	switch {
	case c == ')':
		open := parenOpen(s, end-1)
		if open < 0 {
			return 0, false
		}
		k := open
		for k > 0 && unicode.IsSpace(rune(s[k-1])) {
			k--
		}
		for k > 0 && isIdentCont(s[k-1]) {
			k--
		}
		return k, true
	case c == '\'':
		i := end - 1
		for i > 0 {
			i--
			if s[i] == '\'' {
				if i > 0 && s[i-1] == '\'' {
					i--
					continue
				}
				return i, true
			}
		}
		return 0, false
	case c == '?':
		return end - 1, true
	case isIdentCont(c):
		i := end
		for i > 0 && (isIdentCont(s[i-1]) || s[i-1] == '.') {
			i--
		}
		return i, true
	default:
		return 0, false
	}
}

func operandAfter(s string, start int) (string, int, bool) {
	j := skipSpace(s, start)
	if j >= len(s) {
		return "", 0, false
	}
	switch {
	case s[j] == '?':
		return s[j : j+1], j + 1, true
	case s[j] == '\'':
		var b strings.Builder
		end, ok := copyLiteral(&b, s, j)
		if !ok {
			return "", 0, false
		}
		return b.String(), end, true
	case s[j] == '(':
		end := matchParen(s, j)
		if end < 0 {
			return "", 0, false
		}
		return s[j : end+1], end + 1, true
	case isIdentStart(s[j]):
		i := j + 1
		for i < len(s) && (isIdentCont(s[i]) || s[i] == '.') {
			i++
		}
		k := skipSpace(s, i)
		if k < len(s) && s[k] == '(' {
			if end := matchParen(s, k); end >= 0 {
				return s[j : end+1], end + 1, true
			}
		}
		return s[j:i], i, true
	case s[j] >= '0' && s[j] <= '9':
		i := j + 1
		for i < len(s) && ((s[i] >= '0' && s[i] <= '9') || s[i] == '.') {
			i++
		}
		return s[j:i], i, true
	default:
		return "", 0, false
	}
}

func parenOpen(s string, close int) int {
	depth := 0
	inStr := false
	var stack []int
	for i := 0; i <= close && i < len(s); i++ {
		c := s[i]
		if inStr {
			if c == '\\' && i+1 < len(s) {
				i++
				continue
			}
			if c == '\'' {
				if i+1 < len(s) && s[i+1] == '\'' {
					i++
					continue
				}
				inStr = false
			}
			continue
		}
		switch c {
		case '\'':
			inStr = true
		case '(':
			stack = append(stack, i)
			depth++
		case ')':
			if len(stack) == 0 {
				return -1
			}
			open := stack[len(stack)-1]
			stack = stack[:len(stack)-1]
			depth--
			if i == close {
				return open
			}
		}
	}
	if depth != 0 {
		return -1
	}
	return -1
}

// rewriteDeleteOrdered turns MySQL's DELETE ... ORDER BY ... LIMIT into a
// ctid filter. Postgres has no ORDER BY on DELETE.
func rewriteDeleteOrdered(s string) string {
	lead := len(s) - len(strings.TrimLeft(s, " \t\r\n"))
	out, ok := deleteOrdered(s[lead:])
	if !ok {
		return s
	}
	return s[:lead] + out
}

func deleteOrdered(s string) (string, bool) {
	i := 0
	_, next, ok := keywordAt(s, i, "delete")
	if !ok {
		return "", false
	}
	i = skipSpace(s, next)
	_, next, ok = keywordAt(s, i, "from")
	if !ok {
		return "", false
	}
	i = skipSpace(s, next)
	table, n, ok := readIdentAt(s, i)
	if !ok {
		return "", false
	}
	i = skipSpace(s, n)
	_, next, ok = keywordAt(s, i, "where")
	if !ok {
		return "", false
	}
	i = skipSpace(s, next)
	chunk, at, ok := readUntilKeyword(s, i, "order", "limit")
	if !ok {
		return "", false
	}
	cond := chunk
	order := ""
	if _, _, isOrder := keywordAt(s, at, "order"); isOrder {
		at = skipSpace(s, at+len("order"))
		_, next, ok = keywordAt(s, at, "by")
		if !ok {
			return "", false
		}
		at = skipSpace(s, next)
		order, at, ok = readUntilKeyword(s, at, "limit")
		if !ok {
			return "", false
		}
	}
	_, next, ok = keywordAt(s, at, "limit")
	if !ok {
		return "", false
	}
	limit := strings.TrimSpace(s[next:])
	if limit == "" || strings.TrimSpace(cond) == "" {
		return "", false
	}
	inner := "SELECT ctid FROM " + table + " WHERE " + strings.TrimSpace(cond)
	if strings.TrimSpace(order) != "" {
		inner += " ORDER BY " + strings.TrimSpace(order)
	}
	inner += " LIMIT " + limit
	return "DELETE FROM " + table + " WHERE ctid IN (" + inner + ")", true
}

// rewriteUpdateJoin turns MySQL UPDATE ... JOIN into UPDATE ... FROM.
// A SET that writes a second table becomes one statement with a
// data-modifying CTE, so both writes still commit together.
func rewriteUpdateJoin(s string) string {
	lead := len(s) - len(strings.TrimLeft(s, " \t\r\n"))
	out, ok := updateJoin(s[lead:])
	if !ok {
		return s
	}
	return s[:lead] + out
}

func updateJoin(s string) (string, bool) {
	i := 0
	_, next, ok := keywordAt(s, i, "update")
	if !ok {
		return "", false
	}
	i = skipSpace(s, next)
	table, n, ok := readIdentAt(s, i)
	if !ok {
		return "", false
	}
	i = skipSpace(s, n)
	alias, n, ok := readIdentAt(s, i)
	if !ok || strings.EqualFold(alias, "set") || strings.EqualFold(alias, "join") {
		return "", false
	}
	i = skipSpace(s, n)
	if _, _, ok := keywordAt(s, i, "join"); !ok {
		return "", false
	}
	var froms, ons []string
	var onStarts, onEnds []int
	for {
		i = skipSpace(s, i)
		_, next, ok = keywordAt(s, i, "join")
		if !ok {
			break
		}
		i = skipSpace(s, next)
		joined, n, ok := readIdentAt(s, i)
		if !ok {
			return "", false
		}
		i = skipSpace(s, n)
		item := joined
		if ja, jn, ok := readIdentAt(s, i); ok && !strings.EqualFold(ja, "on") && !strings.EqualFold(ja, "set") && !strings.EqualFold(ja, "join") {
			item += " " + ja
			i = skipSpace(s, jn)
		}
		_, next, ok = keywordAt(s, i, "on")
		if !ok {
			return "", false
		}
		i = skipSpace(s, next)
		onStart := i
		on, n, ok := readUntilKeyword(s, i, "join", "set")
		if !ok {
			return "", false
		}
		froms = append(froms, item)
		ons = append(ons, strings.TrimSpace(on))
		onStarts = append(onStarts, onStart)
		onEnds = append(onEnds, n)
		i = n
	}
	_, next, ok = keywordAt(s, i, "set")
	if !ok || len(froms) == 0 {
		return "", false
	}
	i = skipSpace(s, next)
	setStart := i
	set, setEnd, whereOK := readUntilKeyword(s, i, "where")
	whereStart := -1
	var where string
	if whereOK {
		_, next, ok = keywordAt(s, setEnd, "where")
		if !ok {
			return "", false
		}
		whereStart = next
		where = strings.TrimSpace(s[next:])
	}
	rewritten, ok := qualifySet(set, alias)
	if !ok {
		return multiTableUpdate(s, table, alias, froms, onStarts, onEnds, setStart, setEnd, whereStart)
	}
	var conds []string
	for _, on := range ons {
		conds = append(conds, "("+on+")")
	}
	if where != "" {
		conds = append(conds, "("+where+")")
	}
	return "UPDATE " + table + " " + alias + " SET " + rewritten + " FROM " + strings.Join(froms, ", ") +
		" WHERE " + strings.Join(conds, " AND "), true
}

func qualifySet(set, alias string) (string, bool) {
	prefix := strings.ToLower(alias) + "."
	var out []string
	for _, part := range splitArgs(set) {
		left, right, ok := strings.Cut(part, "=")
		if !ok {
			return "", false
		}
		left = strings.TrimSpace(left)
		low := strings.ToLower(left)
		if strings.Contains(left, ".") {
			if !strings.HasPrefix(low, prefix) {
				return "", false
			}
			left = left[len(prefix):]
		}
		if left == "" {
			return "", false
		}
		out = append(out, left+" = "+strings.TrimSpace(right))
	}
	if len(out) == 0 {
		return "", false
	}
	return strings.Join(out, ", "), true
}

// qualifyConflictRHS prefixes a bare column on the right of an ON CONFLICT
// assignment with table, so Postgres reads the existing row. The left side
// stays bare. A name followed by '(' is a function, and one followed or
// preceded by '.' is already qualified (EXCLUDED.col, table.col).
func qualifyConflictRHS(table, set string) string {
	var b strings.Builder
	depth := 0
	lhs := true
	i := 0
	for i < len(set) {
		if advance, ok := copyLiteral(&b, set, i); ok {
			i = advance
			continue
		}
		switch set[i] {
		case '(':
			depth++
			b.WriteByte('(')
			i++
			continue
		case ')':
			if depth > 0 {
				depth--
			}
			b.WriteByte(')')
			i++
			continue
		case ',':
			if depth == 0 {
				lhs = true
			}
			b.WriteByte(',')
			i++
			continue
		case '=':
			if depth == 0 && lhs && !equalityOp(set, i) {
				lhs = false
				b.WriteByte('=')
				i++
				continue
			}
		}
		if isIdentStart(set[i]) {
			name, next := identAt(set, i)
			if !(lhs && depth == 0) && qualifyName(set, i, next, name) {
				b.WriteString(table)
				b.WriteByte('.')
			}
			b.WriteString(name)
			i = next
			continue
		}
		b.WriteByte(set[i])
		i++
	}
	return b.String()
}

func equalityOp(s string, i int) bool {
	if i > 0 {
		switch s[i-1] {
		case '<', '>', '!':
			return true
		}
	}
	return i+1 < len(s) && (s[i+1] == '=' || s[i+1] == '>')
}

func identAt(s string, i int) (string, int) {
	j := i + 1
	for j < len(s) && isIdentCont(s[j]) {
		j++
	}
	return s[i:j], j
}

func qualifyName(s string, i, next int, name string) bool {
	if i > 0 && s[i-1] == '.' {
		return false
	}
	j := skipSpace(s, next)
	if j < len(s) && (s[j] == '.' || s[j] == '(') {
		return false
	}
	switch strings.ToLower(name) {
	case "and", "or", "not", "null", "true", "false", "is", "in", "like", "between",
		"interval", "microsecond", "second", "minute", "hour", "day", "week", "month", "year", "quarter",
		"as", "distinct", "from", "select", "where", "join", "on", "left", "right", "inner", "outer",
		"cross", "full", "using", "excluded", "asc", "desc", "limit", "offset", "union", "all", "any",
		"some", "exists", "cast", "signed", "unsigned", "integer", "int", "bigint", "numeric", "decimal",
		"float", "double", "real", "boolean", "bool", "date", "time", "timestamp", "json", "jsonb", "text",
		"unknown", "default", "case", "when", "then", "else", "end":
		return false
	default:
		return true
	}
}

// multiTableUpdate writes two tables of one MySQL UPDATE JOIN as a
// data-modifying CTE plus a second UPDATE. Each placeholder becomes the
// $n of its place in the original statement, so a value used by both
// writes keeps the type of the expression it was written in.
func multiTableUpdate(s, table, alias string, froms []string, onStarts, onEnds []int, setStart, setEnd, whereStart int) (string, bool) {
	assigns, ok := parseSetAssigns(s, setStart, setEnd)
	if !ok {
		return "", false
	}
	by := map[string][]setAssign{}
	var order []string
	for _, a := range assigns {
		if _, seen := by[a.alias]; !seen {
			order = append(order, a.alias)
		}
		by[a.alias] = append(by[a.alias], a)
	}
	primary := by[alias]
	if len(primary) == 0 || len(by) != 2 {
		return "", false
	}
	other := ""
	for _, name := range order {
		if name != alias {
			other = name
		}
	}
	otherItem := ""
	for _, item := range froms {
		fields := strings.Fields(item)
		if len(fields) > 0 && strings.EqualFold(fields[len(fields)-1], other) {
			otherItem = item
			break
		}
	}
	if otherItem == "" {
		return "", false
	}
	marks := questionMarks(s)
	whereSQL := joinedWhere(s, onStarts, onEnds, whereStart, marks)
	if whereSQL == "" {
		return "", false
	}
	// Placeholders stay $n in the expression that types them. An args CTE
	// would make every parameter text, and chunks_done is an integer.
	cte := "foundry_upd_" + alias
	var b strings.Builder
	b.WriteString("WITH ")
	b.WriteString(cte)
	b.WriteString(" AS (UPDATE ")
	b.WriteString(table)
	b.WriteByte(' ')
	b.WriteString(alias)
	b.WriteString(" SET ")
	writeAssigns(&b, s, primary, marks)
	if len(froms) > 0 {
		b.WriteString(" FROM ")
		b.WriteString(strings.Join(froms, ", "))
	}
	b.WriteString(" WHERE ")
	b.WriteString(whereSQL)
	// RETURNING * would include the joined table too, so id is ambiguous.
	b.WriteString(" RETURNING ")
	b.WriteString(alias)
	b.WriteString(".*) UPDATE ")
	b.WriteString(otherItem)
	b.WriteString(" SET ")
	writeAssigns(&b, s, by[other], marks)
	b.WriteString(" FROM ")
	b.WriteString(cte)
	b.WriteString(" WHERE ")
	b.WriteString(retargetAlias(whereSQL, alias, cte))
	return b.String(), true
}

type setAssign struct {
	alias, col         string
	exprStart, exprEnd int
}

func parseSetAssigns(s string, start, end int) ([]setAssign, bool) {
	var out []setAssign
	depth := 0
	part := start
	flush := func(to int) bool {
		eq := -1
		d := 0
		for i := part; i < to; i++ {
			if endLit, ok := skipLiteral(s, i); ok {
				i = endLit - 1
				continue
			}
			switch s[i] {
			case '(':
				d++
			case ')':
				if d > 0 {
					d--
				}
			case '=':
				if d == 0 && !equalityOp(s, i) {
					eq = i
					i = to
				}
			}
		}
		if eq < 0 {
			return false
		}
		left := strings.TrimSpace(s[part:eq])
		dot := strings.IndexByte(left, '.')
		if dot <= 0 || strings.Contains(left[dot+1:], ".") {
			return false
		}
		alias, col := left[:dot], strings.TrimSpace(left[dot+1:])
		if alias == "" || col == "" || strings.TrimSpace(s[eq+1:to]) == "" {
			return false
		}
		exprStart := eq + 1
		for exprStart < to && unicode.IsSpace(rune(s[exprStart])) {
			exprStart++
		}
		exprEnd := to
		for exprEnd > exprStart && unicode.IsSpace(rune(s[exprEnd-1])) {
			exprEnd--
		}
		out = append(out, setAssign{alias: alias, col: col, exprStart: exprStart, exprEnd: exprEnd})
		return true
	}
	for i := start; i < end; i++ {
		if endLit, ok := skipLiteral(s, i); ok {
			i = endLit - 1
			continue
		}
		switch s[i] {
		case '(':
			depth++
		case ')':
			if depth > 0 {
				depth--
			}
		case ',':
			if depth == 0 {
				if !flush(i) {
					return nil, false
				}
				part = i + 1
			}
		}
	}
	if !flush(end) {
		return nil, false
	}
	return out, true
}

func writeAssigns(b *strings.Builder, s string, assigns []setAssign, marks map[int]int) {
	for i, a := range assigns {
		if i > 0 {
			b.WriteString(", ")
		}
		b.WriteString(a.col)
		b.WriteByte('=')
		b.WriteString(bindRange(s, a.exprStart, a.exprEnd, marks))
	}
}

func joinedWhere(s string, onStarts, onEnds []int, whereStart int, marks map[int]int) string {
	var preds []string
	for i := range onStarts {
		preds = append(preds, "("+strings.TrimSpace(bindRange(s, onStarts[i], onEnds[i], marks))+")")
	}
	if whereStart >= 0 {
		if w := strings.TrimSpace(bindRange(s, whereStart, len(s), marks)); w != "" {
			preds = append(preds, "("+w+")")
		}
	}
	return strings.Join(preds, " AND ")
}

func questionMarks(s string) map[int]int {
	marks := map[int]int{}
	n := 0
	for i := 0; i < len(s); i++ {
		if end, ok := skipLiteral(s, i); ok {
			i = end - 1
			continue
		}
		if s[i] == '?' {
			n++
			marks[i] = n
		}
	}
	return marks
}

func bindRange(s string, start, end int, marks map[int]int) string {
	var b strings.Builder
	for i := start; i < end; i++ {
		if endLit, ok := skipLiteral(s, i); ok && endLit <= end {
			b.WriteString(s[i:endLit])
			i = endLit - 1
			continue
		}
		if s[i] == '?' {
			fmt.Fprintf(&b, "$%d", marks[i])
			continue
		}
		b.WriteByte(s[i])
	}
	return b.String()
}

func retargetAlias(s, alias, name string) string {
	var b strings.Builder
	for i := 0; i < len(s); {
		if end, ok := skipLiteral(s, i); ok {
			b.WriteString(s[i:end])
			i = end
			continue
		}
		if isIdentStart(s[i]) && (i == 0 || !isIdentCont(s[i-1])) {
			id, next := identAt(s, i)
			if strings.EqualFold(id, alias) && next < len(s) && s[next] == '.' {
				b.WriteString(name)
			} else {
				b.WriteString(id)
			}
			i = next
			continue
		}
		b.WriteByte(s[i])
		i++
	}
	return b.String()
}

// rewriteDeleteJoin turns MySQL's DELETE alias FROM table alias [LEFT] JOIN
// into DELETE FROM ... USING or NOT EXISTS. A LEFT JOIN stays an anti-join
// when the WHERE says that alias's column IS NULL.
func rewriteDeleteJoin(s string) string {
	lead := len(s) - len(strings.TrimLeft(s, " \t\r\n"))
	out, ok := deleteJoin(s[lead:])
	if !ok {
		return s
	}
	return s[:lead] + out
}

func deleteJoin(s string) (string, bool) {
	_, next, ok := keywordAt(s, 0, "delete")
	if !ok {
		return "", false
	}
	i := skipSpace(s, next)
	delAlias, n, ok := readIdentAt(s, i)
	if !ok || strings.EqualFold(delAlias, "from") {
		return "", false
	}
	i = skipSpace(s, n)
	if _, next, ok = keywordAt(s, i, "from"); !ok {
		return "", false
	}
	i = skipSpace(s, next)
	type delTable struct {
		table, alias string
		left         bool
		on           string
	}
	var tables []delTable
	for {
		if len(tables) > 0 {
			i = skipSpace(s, i)
			left := false
			if _, next, ok = keywordAt(s, i, "left"); ok {
				left = true
				i = skipSpace(s, next)
			} else if _, next, ok = keywordAt(s, i, "inner"); ok {
				i = skipSpace(s, next)
			}
			if _, next, ok = keywordAt(s, i, "join"); !ok {
				break
			}
			i = skipSpace(s, next)
			table, n, ok := readIdentAt(s, i)
			if !ok {
				return "", false
			}
			i = skipSpace(s, n)
			alias := table
			if ja, jn, ok := readIdentAt(s, i); ok && !joinStop(ja) {
				alias = ja
				i = skipSpace(s, jn)
			}
			if _, next, ok = keywordAt(s, i, "on"); !ok {
				return "", false
			}
			i = skipSpace(s, next)
			on, n, ok := readUntilKeyword(s, i, "join", "left", "inner", "where", "order", "limit")
			if !ok && !strings.EqualFold(strings.TrimSpace(on), "") && n != len(s) {
				return "", false
			}
			// readUntilKeyword returns ok false at the end, which is a fine ON.
			if strings.TrimSpace(on) == "" {
				return "", false
			}
			tables = append(tables, delTable{table: table, alias: alias, left: left, on: strings.TrimSpace(on)})
			i = n
			continue
		}
		table, n, ok := readIdentAt(s, i)
		if !ok {
			return "", false
		}
		i = skipSpace(s, n)
		alias := table
		if ja, jn, ok := readIdentAt(s, i); ok && !joinStop(ja) {
			alias = ja
			i = skipSpace(s, jn)
		}
		tables = append(tables, delTable{table: table, alias: alias})
	}
	if len(tables) == 0 {
		return "", false
	}
	var where string
	i = skipSpace(s, i)
	if _, next, ok = keywordAt(s, i, "where"); ok {
		where = strings.TrimSpace(s[next:])
	} else if i < len(s) {
		return "", false
	}
	target := -1
	for n := range tables {
		if strings.EqualFold(tables[n].alias, delAlias) {
			target = n
		}
	}
	if target < 0 {
		return "", false
	}
	preds := splitAnd(where)
	var using, conds []string
	for n, table := range tables {
		if table.left {
			var kept []string
			found := false
			for _, pred := range preds {
				if isNullOf(pred, table.alias) {
					if strings.Contains(pred, "?") {
						return "", false
					}
					found = true
					continue
				}
				kept = append(kept, pred)
			}
			if !found {
				return "", false
			}
			preds = kept
			conds = append(conds, "NOT EXISTS (SELECT 1 FROM "+table.table+" "+table.alias+" WHERE "+table.on+")")
			continue
		}
		// The deleted table's ON still chooses its rows. It is not a USING source.
		if strings.TrimSpace(table.on) != "" {
			conds = append(conds, "("+table.on+")")
		}
		if n != target {
			using = append(using, table.table+" "+table.alias)
		}
	}
	for _, pred := range preds {
		if pred != "" {
			conds = append(conds, "("+pred+")")
		}
	}
	var b strings.Builder
	b.WriteString("DELETE FROM ")
	b.WriteString(tables[target].table)
	b.WriteByte(' ')
	b.WriteString(tables[target].alias)
	if len(using) > 0 {
		b.WriteString(" USING ")
		b.WriteString(strings.Join(using, ", "))
	}
	if len(conds) > 0 {
		b.WriteString(" WHERE ")
		b.WriteString(strings.Join(conds, " AND "))
	}
	return b.String(), true
}

func joinStop(word string) bool {
	switch strings.ToLower(word) {
	case "on", "set", "join", "left", "inner", "right", "where", "order", "limit":
		return true
	default:
		return false
	}
}

func splitAnd(s string) []string {
	s = strings.TrimSpace(s)
	if s == "" {
		return nil
	}
	var parts []string
	depth := 0
	start := 0
	for i := 0; i < len(s); i++ {
		if end, ok := skipLiteral(s, i); ok {
			i = end - 1
			continue
		}
		switch s[i] {
		case '(':
			depth++
		case ')':
			if depth > 0 {
				depth--
			}
		default:
			if depth == 0 {
				if _, next, ok := keywordAt(s, i, "and"); ok {
					parts = append(parts, strings.TrimSpace(s[start:i]))
					i = next - 1
					start = next
				}
			}
		}
	}
	parts = append(parts, strings.TrimSpace(s[start:]))
	return parts
}

func isNullOf(pred, alias string) bool {
	p := strings.TrimSpace(pred)
	for strings.HasPrefix(p, "(") && strings.HasSuffix(p, ")") {
		end := matchParen(p, 0)
		if end != len(p)-1 {
			break
		}
		p = strings.TrimSpace(p[1:end])
	}
	name, rest, ok := takeIdent(p)
	if !ok || !strings.EqualFold(name, alias) {
		return false
	}
	rest = strings.TrimSpace(rest)
	if !strings.HasPrefix(rest, ".") {
		return false
	}
	_, rest, ok = takeIdent(strings.TrimSpace(rest[1:]))
	if !ok {
		return false
	}
	rest = strings.TrimSpace(rest)
	_, next, ok := keywordAt(rest, 0, "is")
	if !ok {
		return false
	}
	rest = strings.TrimSpace(rest[next:])
	_, next, ok = keywordAt(rest, 0, "null")
	return ok && strings.TrimSpace(rest[next:]) == ""
}

func readIdentAt(s string, i int) (string, int, bool) {
	if i >= len(s) || !isIdentStart(s[i]) {
		return "", i, false
	}
	j := i + 1
	for j < len(s) && isIdentCont(s[j]) {
		j++
	}
	return s[i:j], j, true
}

// readUntilKeyword copies s[i:] until one of words at parenthesis depth 0.
// The returned index is the start of that word. ok is false at the end.
func readUntilKeyword(s string, i int, words ...string) (string, int, bool) {
	start := i
	depth := 0
	for i < len(s) {
		if end, ok := skipLiteral(s, i); ok {
			i = end
			continue
		}
		switch s[i] {
		case '(':
			depth++
			i++
			continue
		case ')':
			if depth > 0 {
				depth--
			}
			i++
			continue
		}
		if depth == 0 {
			for _, word := range words {
				if _, _, ok := keywordAt(s, i, word); ok {
					return s[start:i], i, true
				}
			}
		}
		i++
	}
	return s[start:], len(s), false
}

func skipLiteral(s string, i int) (int, bool) {
	var b strings.Builder
	return copyLiteral(&b, s, i)
}

func dropLastSpace(b *strings.Builder) {
	cur := b.String()
	if len(cur) == 0 {
		return
	}
	if c := cur[len(cur)-1]; c == ' ' || c == '\t' {
		b.Reset()
		b.WriteString(cur[:len(cur)-1])
	}
}
