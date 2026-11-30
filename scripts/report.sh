set -euo pipefail

printf 'ready=false\n' >> "$GITHUB_OUTPUT"

if [[ ! "$POLL_ATTEMPTS" =~ ^[1-9][0-9]{0,2}$ || ! "$POLL_INTERVAL_SECONDS" =~ ^(0|[1-9][0-9]{0,2})$ ]]; then
  echo "Invalid polling configuration."
  exit 1
fi

encoded_check_name=$(jq -rn --arg name "$CHECK_NAME" '$name | @uri')

if [[ ! "$HEAD_SHA" =~ ^[0-9a-fA-F]{40}$ ]]; then
  echo "Expected a full commit SHA."
  exit 1
fi

for ((attempt = 1; attempt <= POLL_ATTEMPTS; attempt++)); do
  check=$(gh api --paginate "repos/$GH_REPO/commits/$HEAD_SHA/check-runs?check_name=$encoded_check_name&filter=latest&per_page=100" |
    jq -cs '[.[].check_runs[] | select(.app.slug == "sonarqubecloud" and .head_sha == env.HEAD_SHA)] | max_by(.id) // empty')

  if [[ -n "$check" && "$(jq -r '.status' <<< "$check")" == "completed" ]]; then
    check_id=$(jq -r '.id' <<< "$check")
    expected=$(jq -r '.output.annotations_count' <<< "$check")
    annotations=$(gh api --paginate "repos/$GH_REPO/check-runs/$check_id/annotations?per_page=100" | jq -cs 'add // []')
    actual=$(jq 'length' <<< "$annotations")
    {
      printf '### SonarCloud issues\n\n'
      printf '**%s** · %s/%s annotations · [%.7s](%s/%s/commit/%s)\n\n' \
        "$(jq -r '.output.title' <<< "$check")" "$actual" "$expected" \
        "$HEAD_SHA" "$GITHUB_SERVER_URL" "$GH_REPO" "$HEAD_SHA"
      if [[ "$actual" == 0 ]]; then
        echo "No annotations reported."
      else
        printf '| Location | Level | Finding |\n'
        printf '| --- | --- | --- |\n'
        jq -r '
          def cell:
            tostring
            | gsub("&"; "&amp;")
            | gsub("<"; "&lt;")
            | gsub(">"; "&gt;")
            | split("\\") | join("&#92;")
            | split("|") | join("&#124;")
            | split("`") | join("&#96;")
            | gsub("[\\r\\n]+"; "<br>");
          def link_label:
            cell | split("[") | join("&#91;") | split("]") | join("&#93;");
          def location:
            (.path | split("/")) as $parts
            | (if ($parts | length) > 1 then
                 $parts[0] + "/" + $parts[-1]
               else $parts[-1] end) as $name
            | (if .start_line == .end_line then (.start_line | tostring)
               else "\(.start_line)–\(.end_line)" end) as $lines
            | "[" + (($name + ":" + $lines) | link_label) + "]("
              + env.GITHUB_SERVER_URL + "/" + env.GH_REPO + "/blob/" + env.HEAD_SHA + "/"
              + (.path | split("/") | map(@uri) | join("/"))
              + "#L" + (.start_line | tostring)
              + (if .start_line == .end_line then "" else "-L" + (.end_line | tostring) end)
              + ")";
          def finding:
            (.message // "") as $message
            | ((try ($message | capture("(?<url>https://sonarcloud\\.io/[^\\s]+)").url) catch null) // null) as $url
            | ($message | sub("(?m)^\\s*See more on https://sonarcloud\\.io/[^\\s]+\\s*$"; "")
               | sub("^\\s+"; "") | sub("\\s+$"; "")) as $details
            | ((.title // "") | cell)
              + (if $details == "" then "" else "<br>" + ($details | cell) end)
              + (if (.raw_details // "") == "" then "" else "<br>" + (.raw_details | cell) end)
              + (if $url == null then "" else " · [Issue](<" + $url + ">)" end);
          sort_by(.path, .start_line, .start_column, .title)[]
          | [location, (.annotation_level | cell), finding]
          | "| " + join(" | ") + " |"
        ' <<< "$annotations"
      fi
      printf '\n[Open SonarCloud analysis](%s)\n' "$(jq -r '.details_url' <<< "$check")"
    } | tee "$RUNNER_TEMP/sonarcloud-issues.md" | tee -a "$GITHUB_STEP_SUMMARY"
    if [[ "$actual" != "$expected" ]]; then
      echo "::error::SonarCloud annotation count does not match the check output."
      exit 1
    fi
    echo "ready=true" >> "$GITHUB_OUTPUT"
    exit 0
  fi

  echo "Waiting for SonarCloud analysis of $HEAD_SHA ($attempt/$POLL_ATTEMPTS)."
  if (( attempt < POLL_ATTEMPTS )); then
    sleep "$POLL_INTERVAL_SECONDS"
  fi
done

echo "::warning::SonarCloud analysis did not complete within the reporting window."
printf '## SonarCloud issues\n\nAnalysis did not complete for commit `%s`.\n' "$HEAD_SHA" >> "$GITHUB_STEP_SUMMARY"
