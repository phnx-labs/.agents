/* main-branch-guard.c: the "certainly allowed" half of main-branch-guard.sh.
 *
 * Reads the same PreToolUse payload. Exit 0: the shell guard would allow it.
 * Any other exit: not certain, ask main-branch-guard.sh. It never denies, so
 * deny messages, remote hosts, worktree bases and gitignore stay in the shell.
 * The only dangerous bug here is an exit 0 the shell guard would deny: when a
 * case is unusual, defer(). Functions name the shell function they follow. */
#include <errno.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#define INPUT_MAX (4u << 20)
#define MAX_DEPTH 8

static _Noreturn void defer(const char *why) { puts(why); exit(3); }
static _Noreturn void allow(void) { exit(0); }

static void *xalloc(size_t n) {
  void *p = malloc(n ? n : 1);
  if (!p) defer("memory");
  return p;
}
static char *dupn(const char *s, size_t n) {
  char *p = xalloc(n + 1);
  memcpy(p, s, n);
  p[n] = 0;
  return p;
}
static char *join(const char *a, const char *b, const char *c) {
  size_t x = strlen(a), y = strlen(b), z = strlen(c);
  char *p = xalloc(x + y + z + 1);
  memcpy(p, a, x); memcpy(p + x, b, y); memcpy(p + x + y, c, z + 1);
  return p;
}

typedef struct { char **v; size_t n, cap; } List;
static void push(List *l, char *s) {
  if (l->n == l->cap) {
    l->cap = l->cap ? l->cap * 2 : 16;
    l->v = realloc(l->v, l->cap * sizeof *l->v);
    if (!l->v) defer("memory");
  }
  l->v[l->n++] = s;
}

static int starts(const char *s, const char *p) { return strncmp(s, p, strlen(p)) == 0; }
static int blank(char c) { return c == ' ' || c == '\t' || c == '\n'; }
static int alpha_(char c) { return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_'; }
static int word_(char c) { return alpha_(c) || (c >= '0' && c <= '9'); }
static int wrapped(const char *s, char q) { size_t n = strlen(s); return n >= 2 && s[0] == q && s[n - 1] == q; }
static int globby(const char *s) { return strpbrk(s, "*?[") != NULL; }
static const char *base(const char *s) { const char *p = strrchr(s, '/'); return p ? p + 1 : s; }
static int drive(const char *s) { return alpha_(s[0]) && s[0] != '_' && s[1] == ':' && s[2] == '/'; }

/* The shell's [[:space:]] follows the locale. Defer on anything it could read as
 * a space that this file would not, and on bytes that are not UTF-8. */
static void vet(const char *str) {
  const unsigned char *s = (const unsigned char *)str;
  while (*s) {
    unsigned c = *s++;
    if (c < 0x80) {
      if ((c < 0x20 && c != '\t' && c != '\n') || c == 0x7f) defer("control-char");
      continue;
    }
    int more = c >= 0xf0 && c <= 0xf4 ? 3 : c >= 0xe0 && c < 0xf0 ? 2 : c >= 0xc2 && c < 0xe0 ? 1 : 0;
    if (!more) defer("not-utf8");
    unsigned cp = c & (0x3fu >> more);
    for (int i = 0; i < more; i++) {
      if ((*s & 0xc0) != 0x80) defer("not-utf8");
      cp = cp << 6 | (*s++ & 0x3f);
    }
    if (cp == 0x85 || cp == 0xa0 || cp == 0x1680 || cp == 0x180e || (cp >= 0x2000 && cp <= 0x200f) ||
        (cp >= 0x2028 && cp <= 0x202f) || (cp >= 0x205f && cp <= 0x2064) || cp == 0x3000 || cp == 0xfeff)
      defer("unicode-space");
  }
}

/* --- payload ------------------------------------------------------------- */

enum { TOOL, TOOL_C, CWD, PATH_, PATH_C, NB, NB_C, CMD, CMD_C, NFIELDS };
static char *field[NFIELDS];
static const char *js;

static void ws(void) { while (*js == ' ' || *js == '\t' || *js == '\n' || *js == '\r') js++; }
static unsigned hex4(void) {
  unsigned v = 0;
  for (int i = 0; i < 4; i++) {
    char c = *js++;
    if (c >= '0' && c <= '9') v = v << 4 | (unsigned)(c - '0');
    else if (c >= 'a' && c <= 'f') v = v << 4 | (unsigned)(c - 'a' + 10);
    else if (c >= 'A' && c <= 'F') v = v << 4 | (unsigned)(c - 'A' + 10);
    else defer("json");
  }
  return v;
}
static char *jstring(void) {
  if (*js++ != '"') defer("json");
  char *out = xalloc(strlen(js) + 1), *o = out;
  for (;;) {
    unsigned char c = (unsigned char)*js++;
    if (c < 0x20) defer("json");
    if (c == '"') break;
    if (c != '\\') { *o++ = (char)c; continue; }
    switch (*js++) {
      case '"': *o++ = '"'; break;
      case '\\': *o++ = '\\'; break;
      case '/': *o++ = '/'; break;
      case 'b': *o++ = '\b'; break;
      case 'f': *o++ = '\f'; break;
      case 'n': *o++ = '\n'; break;
      case 'r': *o++ = '\r'; break;
      case 't': *o++ = '\t'; break;
      case 'u': {
        unsigned u = hex4();
        if (u >= 0xd800 && u < 0xdc00) {
          if (js[0] != '\\' || js[1] != 'u') defer("json");
          js += 2;
          unsigned lo = hex4();
          if (lo < 0xdc00 || lo > 0xdfff) defer("json");
          u = 0x10000 + ((u - 0xd800) << 10) + (lo - 0xdc00);
        } else if (u == 0 || (u >= 0xdc00 && u <= 0xdfff)) defer("json");
        if (u < 0x80) *o++ = (char)u;
        else if (u < 0x800) { *o++ = (char)(0xc0 | u >> 6); *o++ = (char)(0x80 | (u & 0x3f)); }
        else if (u < 0x10000) { *o++ = (char)(0xe0 | u >> 12); *o++ = (char)(0x80 | (u >> 6 & 0x3f)); *o++ = (char)(0x80 | (u & 0x3f)); }
        else { *o++ = (char)(0xf0 | u >> 18); *o++ = (char)(0x80 | (u >> 12 & 0x3f)); *o++ = (char)(0x80 | (u >> 6 & 0x3f)); *o++ = (char)(0x80 | (u & 0x3f)); }
        break;
      }
      default: defer("json");
    }
  }
  *o = 0;
  return out;
}

enum { ROOT, INPUT, INPUT_C, OTHER };
static int slot(int ctx, const char *k) {
  if (ctx == ROOT) return !strcmp(k, "tool_name") ? TOOL : !strcmp(k, "toolName") ? TOOL_C : !strcmp(k, "cwd") ? CWD : -1;
  if (ctx == OTHER) return -1;
  int camel = ctx == INPUT_C;
  return !strcmp(k, "file_path") ? PATH_ + camel : !strcmp(k, "notebook_path") ? NB + camel : !strcmp(k, "command") ? CMD + camel : -1;
}
static int literal(const char *w) { if (!starts(js, w)) return 0; js += strlen(w); return 1; }
static void digits(void) {
  size_t n = strspn(js, "0123456789");
  if (!n) defer("json");
  js += n;
}
static void number(void) {
  if (*js == '-') js++;
  if (*js == '0') js++; else digits();
  if (*js == '.') { js++; digits(); }
  if (*js == 'e' || *js == 'E') { js++; if (*js == '+' || *js == '-') js++; digits(); }
}
static void value(int ctx, int depth) {
  if (depth > 64) defer("json");
  ws();
  if (*js == '{') {
    js++; ws();
    if (*js == '}') { js++; return; }
    for (;;) {
      ws();
      char *k = jstring();
      ws();
      if (*js++ != ':') defer("json");
      ws();
      int f = slot(ctx, k), child = OTHER;
      static int seen[NFIELDS + 2];
      if (ctx == ROOT && !strcmp(k, "tool_input")) child = INPUT;
      if (ctx == ROOT && !strcmp(k, "toolInput")) child = INPUT_C;
      /* jq keeps the last of a repeated key, null included. */
      if ((f >= 0 && seen[f]++) || (child != OTHER && seen[NFIELDS + child - INPUT]++)) defer("json-duplicate");
      if (f >= 0 && *js == '"') {
        field[f] = jstring();
      } else if ((f >= 0 || child != OTHER) && literal("null")) {
      } else {
        if (f >= 0 || (child != OTHER && *js != '{')) defer("json-type");
        value(child, depth + 1);
      }
      ws();
      if (*js == ',') { js++; continue; }
      if (*js++ != '}') defer("json");
      return;
    }
  }
  if (*js == '[') {
    js++; ws();
    if (*js == ']') { js++; return; }
    for (;;) {
      value(OTHER, depth + 1);
      ws();
      if (*js == ',') { js++; continue; }
      if (*js++ != ']') defer("json");
      return;
    }
  }
  if (*js == '"') { jstring(); return; }
  if (literal("true") || literal("false") || literal("null")) return;
  number();
}
static char *get(int snake, int camel) {
  char *s = field[snake] ? field[snake] : camel >= 0 ? field[camel] : NULL;
  if (!s) return "";
  /* jq keeps an empty string; the node and python fallbacks go on to the twin. */
  if (!*s && camel >= 0 && field[snake] && field[camel]) defer("json-empty");
  for (size_t n = strlen(s); n && s[n - 1] == '\n'; n--) s[n - 1] = 0;
  return s;
}

/* --- where a directory is -------------------------------------------------- */

static const char *cwd, *home;

static int is_dir(const char *p) { struct stat st; return stat(p, &st) == 0 && S_ISDIR(st.st_mode); }

/* git_facts_in_primary_tree without git: 0 only for a linked worktree or no repo. */
static int maybe_primary(const char *dir) {
  char p[PATH_MAX + 8];
  if (!realpath(dir, p)) defer("realpath");
  for (;;) {
    size_t n = strlen(p);
    struct stat st;
    strcpy(p + n, n == 1 ? ".git" : "/.git");
    if (stat(p, &st) == 0) {
      if (!S_ISREG(st.st_mode)) return 1;
      char line[PATH_MAX + 16];
      FILE *f = fopen(p, "r");
      if (!f || !fgets(line, sizeof line, f)) return 1;
      fclose(f);
      line[strcspn(line, "\n")] = 0;
      if (!starts(line, "gitdir: /") || !strstr(line, "/worktrees/")) return 1;
      return access(join(line + 8, "/config.worktree", ""), F_OK) == 0;
    }
    if (errno != ENOENT && errno != ENOTDIR) return 1;
    p[n] = 0;
    if (n == 1) return 0;
    char *cut = strrchr(p, '/');
    if (cut == p) p[1] = 0; else *cut = 0;
  }
}

/* guard_own_dir */
static void not_own(const char *dir) {
  const char *real = getenv("AGENTS_REAL_HOME"), *h = real && *real ? real : home;
  static const char *const OWN[] = {"/.agents/.cache/shims/hooks", "/.agents/.cache/state/hooks/main-branch-guard", NULL};
  struct stat a, b;
  if (stat(dir, &a)) return;
  for (const char *const *o = OWN; *o; o++)
    if (!stat(join(h, *o, ""), &b) && a.st_dev == b.st_dev && a.st_ino == b.st_ino) defer("guard-own-file");
}

/* The nearest existing directory at or above an absolute path. */
static char *existing_dir(const char *path, int include_self) {
  if (path[0] != '/') defer("relative-path");
  char *p = dupn(path, strlen(path));
  while (!include_self || !is_dir(p)) {
    include_self = 1;
    size_t n = strlen(p);
    while (n > 1 && p[n - 1] == '/') n--;
    while (n > 0 && p[n - 1] != '/') n--;
    while (n > 1 && p[n - 1] == '/') n--;
    p[n ? n : 1] = 0;
    if (n <= 1) break;
  }
  return p;
}

/* --- command string -------------------------------------------------------- */

static List vars;             /* names _mbg_note_assignment recorded */
static char *dest_cwd;        /* WRITE_DEST_CWD; NULL when a cd made it unknowable */
static int cd_seen, cd_primary, cd_write; /* cd_write: a cd may put relative writes in a primary */

static int assigned(const char *name, size_t n) {
  if (n == 4 && !memcmp(name, "HOME", 4)) return 1; /* _mbg_var_get always knows it */
  for (size_t i = 0; i < vars.n; i++)
    if (strlen(vars.v[i]) == n && !memcmp(vars.v[i], name, n)) return 1;
  return 0;
}
/* A leading $NAME: 1 when _mbg_expand_leading_var could resolve it. */
static int resolvable(const char *s) {
  if (s[1] == '{') return assigned(s + 2, strcspn(s + 2, "}"));
  size_t n = 0;
  while (word_(s[1 + n])) n++;
  return n && assigned(s + 1, n);
}

/* _mbg_lexical_path, for a path starting / or ~/ */
static char *lexical(const char *in) {
  const char *prefix = in[0] == '/' ? "/" : "~/";
  char *s = dupn(in + strlen(prefix), strlen(in) - strlen(prefix));
  List st = {0};
  for (char *c = s; c;) {
    char *e = strchr(c, '/');
    if (e) *e++ = 0;
    if (!strcmp(c, "..")) { if (st.n) st.n--; }
    else if (*c && strcmp(c, ".")) push(&st, c);
    c = e;
  }
  char *out = xalloc(strlen(in) + 1);
  strcpy(out, prefix);
  char *o = out + strlen(prefix);
  for (size_t i = 0; i < st.n; i++) {
    if (i) *o++ = '/';
    size_t n = strlen(st.v[i]);
    memcpy(o, st.v[i], n);
    o += n;
  }
  *o = 0;
  return out;
}

/* write_on_destination, local destinations only */
static void write_to(const char *p) {
  if (strchr(p, '\\') || globby(p) || drive(p)) defer("write-odd-path");
  if (p[0] == '$') {
    if (starts(p, "$HOME") || starts(p, "${HOME") || resolvable(p)) defer("write-variable");
    return;
  }
  if (p[0] != '/' && !starts(p, "~/")) {
    if (!dest_cwd || cd_write) defer("write-after-cd");
    p = join(dest_cwd, "/", p);
  }
  p = lexical(p);
  if (strstr(p, "/.agents/worktrees/")) return;
  not_own(existing_dir(p[0] == '~' ? join(home, "/", p + 2) : p, 1));
  int system_repo = !strcmp(p, "~/.agents/.system") || starts(p, "~/.agents/.system/");
  if (!system_repo && (!strcmp(p, "~/.agents") || starts(p, "~/.agents/"))) return;
  if (!strcmp(p, "/dev/null") || !strcmp(p, "/dev/stdout") || !strcmp(p, "/dev/stderr") || !strcmp(p, "/dev/tty") || starts(p, "/dev/fd/")) return;
  if (p[0] == '~') p = join(home, "/", p + 2);
  if (maybe_primary(existing_dir(p, 1))) defer("write-primary");
}

/* _mbg_strip_heredoc_bodies */
static char *strip_heredocs(const char *in) {
  size_t len = strlen(in);
  char *out = xalloc(len + 2), *o = out, *tag = NULL;
  const char *held = NULL;
  int tabs = 0;
  for (const char *l = in; l;) {
    const char *e = strchr(l, '\n');
    size_t n = e ? (size_t)(e - l) : strlen(l);
    if (tag) {
      const char *t = l;
      size_t m = n;
      while (tabs && m && *t == '\t') { t++; m--; }
      if (m == strlen(tag) && !memcmp(t, tag, m)) { tag = NULL; held = NULL; }
      else if (!held) held = l;
      l = e ? e + 1 : NULL;
      continue;
    }
    char *scan = xalloc(n + 1);
    size_t k = 0;
    for (size_t i = 0; i < n;) {
      if (i + 2 < n && l[i] == '<' && l[i + 1] == '<' && l[i + 2] == '<') { scan[k++] = ' '; i += 3; }
      else scan[k++] = l[i++];
    }
    scan[k] = 0;
    int dq = 0, sq = 0, opens = 0, closes = 0;
    for (size_t i = 0; i < k; i++) {
      if (scan[i] == '<' && scan[i + 1] == '<') {
        size_t j = i + 2;
        int dash = scan[j] == '-';
        j += (size_t)dash;
        while (scan[j] == ' ' || scan[j] == '\t') j++;
        if (scan[j] == '"' || scan[j] == '\'') j++;
        if (alpha_(scan[j])) {
          size_t b = j;
          while (word_(scan[j])) j++;
          if ((unsigned char)scan[j] >= 0x80) defer("heredoc-tag");
          if (opens > closes || (dq % 2 == 0 && sq % 2 == 0)) { tag = dupn(scan + b, j - b); tabs = dash; }
          break;
        }
        if ((unsigned char)scan[j] >= 0x80) defer("heredoc-tag");
      }
      if (scan[i] == '"') dq++;
      if (scan[i] == '\'') sq++;
      if (scan[i] == '$' && scan[i + 1] == '(') opens++;
      if (scan[i] == ')') closes++;
    }
    memcpy(o, l, n); o += n; *o++ = '\n';
    l = e ? e + 1 : NULL;
  }
  if (held) { size_t n = strlen(held); memcpy(o, held, n); o += n; }
  *o = 0;
  return out;
}

/* git_split_chains, then the caller's newline-only word split: a newline inside
 * quotes ends a segment too, and empty segments vanish. */
static List split_chains(const char *s) {
  List segs = {0};
  size_t n = strlen(s), k = 0;
  char *cur = xalloc(n + 1);
  int sq = 0, dq = 0, esc = 0;
  for (size_t i = 0; i <= n; i++) {
    char c = s[i], nx = c ? s[i + 1] : 0, pv = i ? s[i - 1] : 0;
    int cut = !c || c == '\n', plain = !esc && !sq && !dq;
    if (c && esc) esc = 0;
    else if (c == '\\' && !sq) esc = 1;
    else if (c == '\'' && !dq) sq = !sq;
    else if (c == '"' && !sq) dq = !dq;
    else if (plain && (c == ';' || (c == '|' && pv != '>') || (c == '&' && (nx == '&' || (nx != '>' && pv != '>' && pv != '<'))))) {
      cut = 1;
      if ((c == '|' && nx == '|') || (c == '&' && nx == '&')) i++;
    }
    if (!cut) { cur[k++] = c; continue; }
    size_t b = 0, e = k;
    while (b < e && blank(cur[b])) b++;
    while (e > b && blank(cur[e - 1])) e--;
    if (e > b) push(&segs, dupn(cur + b, e - b));
    k = 0;
  }
  return segs;
}

/* _mbg_note_assignment: 1 when the whole segment is a plain NAME=value */
static int note_assignment(const char *s) {
  size_t n = 0;
  if (starts(s, "export ")) s += 7;
  if (!alpha_(s[0])) return 0;
  while (word_(s[n])) n++;
  if (s[n] != '=') return 0;
  char *v = dupn(s + n + 1, strlen(s + n + 1));
  if (wrapped(v, '"') || wrapped(v, '\'')) { v++; v[strlen(v) - 1] = 0; }
  size_t m = strlen(v);
  int subst = (m >= 3 && starts(v, "$(") && v[m - 1] == ')') || wrapped(v, '`');
  if (!subst && strpbrk(v, " \t")) {
    if (strpbrk(v, "\"'\\") || s[n + 1] == '"' || s[n + 1] == '\'') push(&vars, dupn(s, n));
    return 0;
  }
  push(&vars, dupn(s, n));
  return 1;
}

/* _mbg_note_cd and _mbg_leading_cd. The shell may move cwd to a leading cd; here
 * cwd never moves, so a cd into a possible primary tree defers every later git
 * write, and so does a relative -C after any cd. */
static void note_cd(const char *arg, int grouped) {
  cd_seen = 1;
  if (grouped || strpbrk(arg, "\"'\\)") || *arg == '-') cd_primary = cd_write = 1;
  if (globby(arg)) defer("cd-glob");
  while (blank(*arg)) arg++;
  char *a = dupn(arg, strlen(arg));
  if (wrapped(a, '"') || wrapped(a, '\'')) { a++; a[strlen(a) - 1] = 0; }
  else if (!*a || *a == '-' || strpbrk(a, " \t")) return;
  if (a[0] == '~' && (!a[1] || a[1] == '/')) a = join(home, a + 1, "");
  else if (a[0] == '$' && resolvable(a)) { cd_primary = cd_write = 1; return; }
  if (strpbrk(a, "$`")) return;
  if (a[0] != '/') {
    if (!dest_cwd) { cd_primary = cd_write = 1; return; }
    const char *from = dest_cwd[0] == '~' ? join(home, dest_cwd + 1, "") : dest_cwd;
    char *b = join(from, "/", a);
    if (is_dir(b) && maybe_primary(b)) cd_primary = cd_write = 1;
    a = join(cwd, "/", a);
  }
  if (is_dir(a) && maybe_primary(a)) cd_primary = cd_write = 1;
}

static const char *strip_assigns(const char *s) {
  for (;;) {
    size_t n = 0;
    if (!alpha_(s[0])) return s;
    while (word_(s[n])) n++;
    if (s[n] != '=') return s;
    while (s[n] && !blank(s[n])) n++;
    if (!s[n]) return s;
    while (blank(s[n])) n++;
    s += n;
  }
}

/* _write_extract_redirects */
static void scan_redirects(const char *s) {
  size_t n = strlen(s);
  int sq = 0, dq = 0, esc = 0;
  for (size_t i = 0; i < n; i++) {
    char c = s[i];
    if (esc) { esc = 0; continue; }
    if (c == '\\' && !sq) { esc = 1; continue; }
    if (c == '\'' && !dq) { sq = !sq; continue; }
    if (c == '"' && !sq) { dq = !dq; continue; }
    if (c != '>' || sq || dq) continue;
    int dup = s[i + 1] == '&';
    if (s[i + 1] == '>' || s[i + 1] == '|' || dup) i++;
    size_t j = i + 1, k = 0;
    while (j < n && (s[j] == ' ' || s[j] == '\t')) j++;
    char *out = xalloc(n + 1);
    int q1 = 0, q2 = 0, e2 = 0;
    for (; j < n; j++) {
      char d = s[j];
      if (e2) { out[k++] = d; e2 = 0; continue; }
      if (d == '\\' && !q1) { e2 = 1; continue; }
      if (d == '\'' && !q2) { q1 = !q1; continue; }
      if (d == '"' && !q1) { q2 = !q2; continue; }
      if (!q1 && !q2 && strchr(" \t|;&<>", d)) break;
      out[k++] = d;
    }
    out[k] = 0;
    size_t fd = strspn(out, "0123456789");
    if (out[fd] == '-') fd++;
    if (k && !(dup && (!out[fd] || strchr(")}`", out[fd])))) write_to(out);
    i = j - 1;
  }
}

/* _write_tokenize, which drops redirections; the caller's word split drops empty tokens */
static List tokenize(const char *s) {
  List t = {0};
  size_t n = strlen(s), k = 0;
  char *tok = xalloc(n + 1);
  int sq = 0, dq = 0, esc = 0, quoted = 0, bare = 0;
  for (size_t i = 0; i <= n; i++) {
    char c = s[i];
    int plain = !esc && !sq && !dq;
    if (plain && (c == '<' || c == '>')) {
      tok[k] = 0;
      size_t w = 1;
      while (k && tok[0] == '{' && word_(tok[w])) w++;
      if (!quoted && (strspn(tok, "0123456789") == k || (w > 1 && alpha_(tok[1]) && !strcmp(tok + w, "}")))) k = 0;
      else if (c == '>' && k && bare && tok[k - 1] == '&') k--;
      if (k) push(&t, dupn(tok, k));
      k = 0; quoted = 0;
      i += strspn(s + i, "<>|&");
      i += strspn(s + i, " \t");
      for (int q1 = 0, q2 = 0, e2 = 0; i < n; i++) {
        char d = s[i];
        if (e2) e2 = 0;
        else if (d == '\\' && !q1) e2 = 1;
        else if (d == '\'' && !q2) q1 = !q1;
        else if (d == '"' && !q1) q2 = !q2;
        else if (!q1 && !q2 && strchr(" \t\n<>", d)) break;
      }
      i--;
      continue;
    }
    if (!c || (plain && blank(c))) {
      if (k) push(&t, dupn(tok, k));
      k = 0; quoted = 0;
      continue;
    }
    if (esc) { tok[k++] = c; esc = bare = 0; }
    else if (c == '\\' && !sq) esc = quoted = 1;
    else if (c == '\'' && !dq) { sq = !sq; quoted = 1; }
    else if (c == '"' && !sq) { dq = !dq; quoted = 1; }
    else { tok[k++] = c; bare = plain; }
  }
  return t;
}

/* Past leading NAME=value tokens. The shell expands globs here, so `[=g]it` may be git. */
static size_t skip_assigns(const List *t) {
  size_t i = 0;
  for (; i < t->n && strchr(t->v[i], '='); i++) if (globby(t->v[i])) defer("glob-assignment");
  return i;
}

static int in(const char *s, const char *const *set) {
  for (; *set; set++) if (!strcmp(s, *set)) return 1;
  return 0;
}
static const char *const WRITERS[] = {"tee", "scp", "rsync", "cp", "mv", "install", NULL};
static const char *const WRAPPERS[] = {"command", "exec", "nohup", "unbuffer", "caffeinate", "time", "env", NULL};

/* write_scan_segment */
static void scan_writes(const char *seg) {
  scan_redirects(seg);
  List t = tokenize(seg);
  size_t i = skip_assigns(&t);
  if (i == t.n) return;
  const char *cmd = t.v[i++];
  if (strpbrk(cmd, "\"'") || globby(cmd)) defer("odd-command-word");
  if (in(cmd, WRAPPERS)) {
    /* The command it runs is one of the remaining tokens. */
    for (; i < t.n; i++)
      if (in(base(t.v[i]), WRITERS) || !strcmp(t.v[i], "cd") || strpbrk(t.v[i], "\"'") || globby(t.v[i])) defer("wrapped-write");
    return;
  }
  if (!strcmp(cmd, "cd")) {
    cd_seen = 1;
    for (; i < t.n && t.v[i][0] == '-'; i++) if (!strcmp(t.v[i], "--")) { i++; break; }
    if (i == t.n) return;
    const char *d = t.v[i];
    if (strpbrk(d, "$`\\\"'*?[") || drive(d) || (d[0] == '~' && d[1] != '/')) dest_cwd = NULL;
    else if (d[0] == '/' || d[0] == '~') dest_cwd = join(d, "", "");
    else if (dest_cwd) dest_cwd = join(dest_cwd, "/", d);
    return;
  }
  const char *b = base(cmd), *dest = NULL;
  if (!in(b, WRITERS)) return;
  if (!strcmp(b, "install")) defer("install");
  for (; i < t.n; i++) {
    const char *a = t.v[i];
    if (globby(a)) defer("write-glob"); /* may expand to a file named -t */
    if (!strcmp(b, "tee")) { if (a[0] != '-') write_to(a); continue; }
    if (starts(a, "-t") || starts(a, "--target-directory")) defer("target-directory");
    if (a[0] != '-') dest = a;
  }
  if (!dest) return;
  if (strpbrk(dest, "\"'")) defer("write-odd-path");
  if ((!strcmp(b, "scp") || !strcmp(b, "rsync")) && strchr(dest, ':')) defer("remote-copy");
  write_to(dest);
}

/* git_scan_segment and git_on_command */
static void scan_git(const char *seg) {
  List t = {0};
  for (const char *p = seg; *p;) {
    size_t n = strcspn(p, " \t\n");
    if (n) push(&t, dupn(p, n));
    p += n;
    while (blank(*p)) p++;
  }
  size_t i = skip_assigns(&t);
  if (i == t.n) return;
  char *g = t.v[i++];
  if (wrapped(g, '"') || wrapped(g, '\'')) { g++; g[strlen(g) - 1] = 0; }
  if (globby(g)) defer("odd-command-word");
  if (strcmp(base(g), "git")) return;
  char *c = "";
  for (; i < t.n && t.v[i][0] == '-'; i++) {
    if (globby(t.v[i])) defer("git-glob");
    if (!strcmp(t.v[i], "-C")) {
      if (++i == t.n) return;
      c = t.v[i];
      if (globby(c)) defer("git-glob");
      if (strchr(c, '\\')) defer("git-odd-path");
      if (c[0] == '~' || ((c[0] == '"' || c[0] == '\'') && !wrapped(c, c[0])) || strstr(c, "$HOME") || strstr(c, "${HOME}")) defer("git-odd-path");
      if (wrapped(c, '"') || wrapped(c, '\'')) { c++; c[strlen(c) - 1] = 0; }
      if (c[0] == '~' || strpbrk(c, "\"'")) defer("git-odd-path");
    } else if (starts(t.v[i], "--work-tree")) {
      defer("work-tree");
    } else if (!strcmp(t.v[i], "-c") || !strcmp(t.v[i], "--git-dir") || !strcmp(t.v[i], "--namespace")) {
      if (++i == t.n) return;
      if (globby(t.v[i])) defer("git-glob");
    }
  }
  if (i == t.n) return;
  const char *sub = t.v[i];
  if (globby(sub)) defer("git-glob");
  if (!strcmp(sub, "worktree")) {
    if (i + 1 < t.n && (!strcmp(t.v[i + 1], "add") || globby(t.v[i + 1]))) defer("worktree-add");
    return;
  }
  if (strcmp(sub, "commit") && strcmp(sub, "add") && strcmp(sub, "stage")) return;
  if (strchr(c, '$')) {
    if (c[0] == '$' && resolvable(c)) defer("git-variable");
    return;
  }
  if (*c) {
    if (strchr(c, '\\') || drive(c)) defer("git-odd-path");
    if (c[0] != '/') {
      if (cd_seen) defer("git-relative-after-cd");
      c = join(cwd, "/", c);
    }
    if (is_dir(c) && maybe_primary(c)) defer("git-primary");
    return;
  }
  if (cd_primary || maybe_primary(existing_dir(cwd, 1))) defer("git-primary");
}

static void check_command(const char *cmd, int depth);

/* check_segment */
static void check_segment(const char *seg, int depth) {
  if (strstr(seg, "timeout")) {
    char *w = dupn(seg, strlen(seg));
    for (char *p = strtok(w, " \t"); p; p = strtok(NULL, " \t")) {
      char *o = p;
      for (char *q = p; *q; q++) if (*q != '"' && *q != '\'') *o++ = *q;
      *o = 0;
      if (!strcmp(base(p), "timeout") || !strcmp(base(p), "gtimeout")) defer("timeout");
    }
  }
  const char *s = strip_assigns(seg), *inner;
  static const char *const SHELLS[] = {"sh ", "bash ", "/bin/sh ", "/bin/bash ", "/usr/bin/sh ", "/usr/bin/bash ", NULL};
  for (const char *const *p = SHELLS; *p; p++)
    if (starts(s, *p) && (inner = strstr(s, " -c "))) {
      inner += 4;
      while (blank(*inner)) inner++;
      char *q = dupn(inner, strlen(inner));
      if (wrapped(q, '"') || wrapped(q, '\'')) { q++; q[strlen(q) - 1] = 0; }
      check_command(q, depth + 1);
      return;
    }
  if (starts(s, "agents ssh ") || starts(s, "ag ssh ") || starts(s, "ssh ") || strstr(s, "/ssh ")) defer("remote");
  scan_writes(seg);
  scan_git(seg);
}

/* _mbg_ungroup */
static const char *ungroup(const char *s, int *grouped) {
  static const char *const LEAD[] = {"(", "{ ", "! ", "if ", "do ", "then ", "else ", "elif ", "while ", "until ", NULL};
  for (const char *const *l = LEAD; *l;) {
    if (!starts(s, *l)) { l++; continue; }
    s += strlen(*l);
    while (blank(*s)) s++;
    *grouped = 1;
    l = LEAD;
  }
  return s;
}

/* check_command_string */
static void check_command(const char *cmd, int depth) {
  if (depth > MAX_DEPTH) defer("depth");
  List segs = split_chains(strstr(cmd, "<<") ? strip_heredocs(cmd) : cmd);
  for (size_t i = 0; i < segs.n; i++) {
    const char *s = segs.v[i];
    if (note_assignment(s)) continue;
    int grouped = 0;
    s = ungroup(s, &grouped);
    if (!*s) continue;
    int cd = starts(s, "cd") && blank(s[2]);
    if (cd) note_cd(s + 3, grouped);
    char *keep = dest_cwd;
    check_segment(s, depth);
    if (grouped) dest_cwd = keep;
  }
}

int main(void) {
  /* A hook that outlives its timeout is ignored by the harness: never hang. */
  alarm(1);
  static const char *const GITENV[] = {"GIT_DIR", "GIT_WORK_TREE", "GIT_COMMON_DIR", "GIT_CEILING_DIRECTORIES", NULL};
  for (const char *const *e = GITENV; *e; e++) if (getenv(*e)) defer("git-env");
  home = getenv("HOME");
  if (!home || home[0] != '/') defer("home");

  char *buf = xalloc(INPUT_MAX + 1);
  size_t n = fread(buf, 1, INPUT_MAX + 1, stdin);
  if (n > INPUT_MAX || ferror(stdin)) defer("input");
  buf[n] = 0;
  if (strlen(buf) != n) defer("input");
  js = buf;
  ws();
  if (*js != '{') defer("json");
  value(ROOT, 0);
  ws();
  if (*js) defer("json");

  const char *tool = get(TOOL, TOOL_C);
  static const char *const FILE_TOOLS[] = {"Write", "Edit", "MultiEdit", "NotebookEdit", NULL};
  int file_tool = in(tool, FILE_TOOLS);
  if (!file_tool && strcmp(tool, "Bash")) allow();

  cwd = get(CWD, -1);
  vet(cwd);
  if (cwd[0] != '/' || strpbrk(cwd, "\\\n")) defer("cwd");

  if (file_tool) {
    const char *p = get(PATH_, PATH_C);
    if (!*p) p = get(NB, NB_C);
    if (!*p) allow();
    vet(p);
    if (strpbrk(p, "\\\n") || drive(p)) defer("odd-path");
    if (p[0] != '/') p = join(cwd, "/", p);
    not_own(existing_dir(p, 0));
    if (maybe_primary(existing_dir(p, 0))) defer("file-primary");
    allow();
  }

  const char *cmd = get(CMD, CMD_C);
  if (!*cmd) allow();
  vet(cmd);
  dest_cwd = join(cwd, "", "");
  check_command(cmd, 0);
  allow();
}
