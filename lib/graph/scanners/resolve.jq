# Input: raw lines "<src>\x1f<file>\x1f<url>[\x1f<detail>]". Args: $rules (url_rules), $repos (names), $rel.
# Output: SQL upserting one edge (plus an external service node when needed) per resolvable line.
def esc: gsub("'"; "''");
def glob_re: "^" + (gsub("\\."; "\\.") | gsub("\\*"; ".*")) + "$";
($repos | map({(.): true}) | add // {}) as $known
| ($rules.internal_domain // "") as $dom
| split("\u001f") as $f
| ($f[0]) as $src | ($f[1] // "") as $file | ($f[2] // "") as $url | ($f[3] // "") as $detail_override
| ($url | capture("^(?:(?<scheme>https?)://(?<host>[^/:?#\"' ]+)(?::[0-9]+)?)?(?<path>/[^?#\"' ]*)?") // {}) as $u
| (($u.host // "") | ascii_downcase) as $host
| ($u.path // "") as $path
| (($path | split("/") | map(select(length > 0)))[0] // "") as $seg
| if ($host | test("[{}$]")) or ($host == "" and ($url | test("^\\$\\{"))) then empty
  elif $host != "" and ($dom == "" or (($host != $dom) and (($host | endswith("." + $dom)) | not))) then empty
  else
    ( [ ($rules.host_aliases // {}) | to_entries[] as $e | select($host != "" and ($host | test($e.key | glob_re))) | $e.value ][0] ) as $alias
    | ( if $alias then $alias
        elif $known[$seg] then $seg
        elif $host != "" then
            ( [ ($rules.host_patterns // [])[] as $hp
                | ($host | capture($hp.match)?) as $c
                | select($c != null)
                | ($hp.repo | reduce ($c | to_entries[]) as $kv (.; gsub("\\{" + $kv.key + "\\}"; $kv.value)))
                | select($known[.]) ][0] ) // ("external:" + $host)
        else null end ) as $target
    | select($target != null and $target != $src)
    | (if $detail_override != "" then $detail_override
       elif ($target | startswith("external:")) then ($host + $path)
       elif $path != "" then $path else $host end) as $detail
    | (if ($target | startswith("external:"))
       then "INSERT OR IGNORE INTO services(name, path, language, role) VALUES ('\($target | esc)', '', 'external', 'external');\n"
       else "" end)
      + "INSERT OR REPLACE INTO edges(source_service, target_service, relation_type, detail, source_file, confidence, origin) VALUES ('\($src | esc)', '\($target | esc)', '\($rel | esc)', '\($detail[0:160] | esc)', '\($file | esc)', 'high', 'auto');"
  end
