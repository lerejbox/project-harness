# Both callers use format_review REVIEWER ANSWER PATHS. PATHS lists the changed
# files, one per line. A valid report is printed verbatim with its receipt.
# On failure stop prints the reason and exits the current shell with status 1.
stop() { printf 'bug-review: %s\nThe review cannot be trusted: stop and report it rather than carry on unreviewed.\n' "$1" >&2; exit 1; }

format_review() {
  local reviewer=$1 answer=$2 paths=$3 count found
  [ -n "$answer" ] || stop "the review returned nothing."
  count=$(printf '%s\n' "$answer" | awk '
    # The first input lists changed paths. Git quotes special characters,
    # so count quoted entries for scope but never treat them as literal paths.
    FILENAME != "-" {
      total++
      if ($0 !~ /^"/) {
        changed[$0] = 1
        mentioned[tolower($0)] = 1
      }
      next
    }
    # Dots separate name components, never sentences. Allow an optional version.
    function products(text, names, n, i) {
      n = split(text, names, /, (and )?| and /)
      for (i = 1; i <= n; i++)
        if (names[i] !~ /^[[:alnum:]_+-]+([.][[:alnum:]_+-]+)*( [0-9]+([.][0-9]+)*[+]?)?$/) return 0
      return n
    }
    # Compare only unambiguous relative paths. Windows can ignore case and
    # trailing dots, and dot components can refer back to the reviewed file.
    function relative(path, parts, n, i) {
      if (path !~ /^`[[:alnum:]_.\/+-]+`$/) return 0
      n = split(substr(path, 2, length(path) - 2), parts, "/")
      for (i = 1; i <= n; i++)
        if (!length(parts[i]) || parts[i] ~ /[.]$/) return 0
      return 1
    }
    # Only a documentation review can qualify its conclusion with an unchecked
    # dependency claim about another file. Consume every part of that sentence.
    function dependency(text, parts, n, target) {
      if (sub(/^the new "(You need|Requirements|Prerequisites)" line adds /, "", text)) {
        n = split(text, parts, /, and the existing sentence says "(Setup|The installer) checks for (each one|each dependency|them all)[.]" I (did not|didn\047t) check /)
        if (n != 2 || !products(parts[1])) return 0
        text = parts[2]
      }
      if (!sub(/^whether /, "", text)) return 0
      target = text
      sub(/ .*/, "", target)
      if (!relative(target) || tolower(target) == tolower(document)) return 0
      return sub(/^[^ ]+ (actually )?checks for /, "", text) && sub(/[.]$/, "", text) && products(text)
    }
    /^[[:space:]]*$/ { next }
    { sub(/^[[:space:]]+/, ""); sub(/[[:space:]]+$/, ""); sub(/^- /, ""); line = tolower($0) }
    # Direct objects of a coverage statement. Match path identity before
    # interpreting prose. A quoted application input need not be a changed file.
    function review_target(text, read_action, quoted) {
      sub(/([,:;][[:space:]]| (because|due to|since|as) ).*$/, "", text)
      sub(/[.?!]$/, "", text)
      gsub(/\\/, "/", text)
      quoted = text ~ /^`[^`]+`$/
      if (quoted) text = substr(text, 2, length(text) - 2)
      # Git lists paths relative to the root without current-directory components.
      sub(/^([.]\/)+/, "", text)
      gsub(/\/([.]\/)+/, "/", text)
      if (text in mentioned || (quoted && !read_action)) return 1
      return text ~ /^((the|a|this|these|any|all|some|one|[0-9]+|entire|full|whole|remaining|changed|other|(part|parts|rest) of) )*(diff|scope|patch|review|changes?|files?)$/
    }
    function refused(text, description, skipped, read_action, speaker) {
      if (text ~ /^(review[.]md was not followed:|review aborted)/) return 1
      if (text ~ /^((i|we) (have |had )?)?not (reviewed|checked|verified|inspected)([[:space:][:punct:]]|$)/) return 1
      if (text ~ /^incomplete($|[[:space:]]*[[:punct:]–—]+([[:space:]]|$))/) return 1
      if (description) {
        # A finding may describe a failing program or name an INCOMPLETE_STATE.
        if (text ~ /^incomplete(:| (review|coverage|analysis|inspection)([[:space:][:punct:]]|$))/) return 1
        if (text ~ /^one thing (i|we) (did not|didn\047t) verify:/) return 1
        if (text ~ /^(i|we) (could |was |were )?only (able to )?((review|inspect|check)(ed)?|verify|verified) / ||
            text ~ /^(i|we) (reviewed|inspected|checked|verified) only /) return 1
      } else if (text ~ /^incomplete[[:space:]]/) return 1
      speaker = sub(/^(i|we) (was |were |have |had )?/, "", text)
      skipped = sub(/^(skipped|skipping|refused|omitted|ignored|unreviewed|unverified) /, "", text)
      if (!skipped && !sub(/^(could not|cannot|unable to|did not|failed to|can\047t|couldn\047t|didn\047t) /, "", text)) return 0
      if (!description) return 1

      # An explicit review object identifies the task even with a generic verb.
      if (text ~ /^[a-z]+ ((this|the|a) )?review([[:space:][:punct:]]|$)/) return 1
      # A reported message can start with a skipped action. The message must
      # itself be the subject, not an explanation of why the reviewer stopped.
      if (skipped && text ~ /^[^.!?]+ is (printed|shown|displayed|logged) / &&
          text !~ / (because|due to|since|as) /) return 0
      read_action = sub(/^(read|access) /, "", text)
      if (!skipped && !read_action && !sub(/^(inspect|review|check|verify|assess|cover|complete|finish|perform|analyze)( |$)/, "", text)) return 0
      # A reviewer reporting their own inability to inspect something is a
      # coverage failure regardless of how the object is spelled. With no speaker,
      # distinguish review targets from product inputs such as CSV files.
      return speaker || review_target(text, read_action)
    }
    refused(line, 0) { incomplete = 1; next }
    # Accept the same complete statements on one line or several.
    BEGIN {
      severity = "(important|pre_existing|nit)"
      separator = " (— " severity " —|[(]" severity "[)]:)"
      diff_name = "the (entire |full |whole )?diff"
      coverage = "^(i|we) reviewed " diff_name "[.!]?$"
      negative = "^((i|we) found )?no (issues|findings|bugs)"
    }
    function summary_line(text, parts, n, i, markers, plain) {
      sub(/[.!]$/, "", text)
      n = split(text, parts, /[.!][[:space:]]+/)
      for (i = 1; i <= n; i++) {
        if (parts[i] == "review complete" || parts[i] ~ coverage) continue
        if (parts[i] == "(none)") markers++
        else if (parts[i] ~ (negative "( found)?( in " diff_name ")?$")) plain = 1
        else return 0
      }
      clean += markers
      if (plain) summary = 1
      return n > 0
    }
    summary_line(line) { next }
    function clean_claim(text, description) {
      if (description && text ~ (negative " (are|were|is|was) (printed|shown|displayed|logged|returned) ")) return 0
      return text ~ /^\(none\)/ || text ~ (negative "([[:space:][:punct:]]|$)")
    }
    clean_claim(line) { conflict = 1; next }

    # A relative name with spaces can be prose. Compare it with the forward slashes Git uses.
    # The refusal and contradiction checks above take precedence.
    function location(path) {
      if (path ~ /^`[^`]+:[0-9]+`$/) return 1
      if (!sub(/:[0-9]+$/, "", path) || path ~ /`/ || !length(path)) return 0
      if (path ~ /:/) return path ~ /^[A-Za-z]:[\\\/][^:]*[^:[:space:]]$/
      if (path ~ /^\/[^[:space:]]/) return 1
      gsub(/\\/, "/", path)
      return path !~ /[[:space:]]/ || (path in changed)
    }
    function only_path(path) {
      if (path ~ /^`[^`]+`$/) path = substr(path, 2, length(path) - 2)
      return total == 1 && (path in changed)
    }
    # A location does not turn a review status into a finding.
    function finding(text, parts, n, i, content, fragment) {
      # A second finding on this line is invalid even if its closing delimiter is missing.
      if (tolower(text) ~ (":[0-9]+`? (— |[(])" severity "([^[:alnum:]_]|$)")) { unknown = 1; return }
      n = split(text, parts, /[.!?;][[:space:]]+/)
      for (i = 1; i <= n; i++) {
        # Keep the exact Git spelling for a truncated second location.
        fragment = parts[i]
        sub(/[.]$/, "", fragment)
        parts[i] = tolower(parts[i])
        if (match(parts[i], /^the diff only changes /) &&
            substr(fragment, RLENGTH + 1) ~ /^(`[^`]+`|[^[:space:]]+[.][[:alnum:]]+)$/) {
          if (!only_path(substr(fragment, RLENGTH + 1))) incomplete = 1
        } else if (location(fragment)) unknown = 1
        else if (refused(parts[i], 1)) incomplete = 1
        else if (clean_claim(parts[i], 1)) conflict = 1
        else if (!summary_line(parts[i]) && parts[i] ~ /[[:alnum:]]/) content = 1
      }
      if (content) findings++
      else unknown = 1
    }
    match($0, separator " [[:space:]]*") {
      if (!location(substr($0, 1, RSTART - 1))) unknown = 1
      else finding(substr($0, RSTART + RLENGTH))
      next
    }

    /^The diff only changes `[[:alnum:]_.\/+-]+[.]md`[.]/ {
      if (document) unknown = 1
      document = $5
      sub(/[.]$/, "", document)
      if (!relative(document)) unknown = 1
      sub(/^The diff only changes [^ ]+[.]/, "")
      if ($0 == "") next
      if (!sub(/^ It has no (code-level )?(runtime )?bugs/, "")) unknown = 1
      if ($0 == ".") next
      if (!sub(/^, and none of the categories `REVIEW[.]md` asks for \(/, "") ||
          !sub(/\) apply to it[.]$/, "") || !length($0)) unknown = 1
      n = split($0, categories, /, /)
      for (i = 1; i <= n; i++)
        if (categories[i] !~ /^(correctness|security|data loss|efficiency)$/) unknown = 1
      next
    }
    sub(/^One thing I (did not|didn\047t) verify: /, "") {
      if (!document || caveat || !dependency($0)) incomplete = 1
      caveat = 1
      next
    }
    { unknown = 1 }
    END {
      if (incomplete) print "incomplete"
      else if (conflict || clean > 1 || ((clean || summary) && findings)) print "contradictory"
      else if (unknown || (findings && document) || !(clean || summary || findings)) print "format"
      else if (document && !only_path(document)) print "scope"
      else print findings + 0
    }
  ' "$paths" -) || stop "could not parse the review."
  case $count in
    scope) stop "incomplete review: the documentation-only claim conflicts with the changed paths:"$'\n'"$answer" ;;
    incomplete) stop "incomplete review: the report does not cover the full scope."$'\n'"$answer" ;;
    contradictory) stop "contradictory review:"$'\n'"$answer" ;;
    format) stop "unrecognized report format:"$'\n'"$answer" ;;
    *) [[ $count =~ ^[0-9]+$ ]] || stop "could not determine the finding count." ;;
  esac
  printf '%s\n' "$answer"
  case $count in 0) found="no findings" ;; 1) found="1 finding" ;; *) found="$count findings" ;; esac
  echo "bug-review: $reviewer, $found."
}
