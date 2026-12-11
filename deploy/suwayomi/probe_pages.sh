#!/bin/bash
# probe_pages.sh -- times one page-list fetch (fetchChapterPages) of a source on
# the local Suwayomi and prints the seconds. Exit 1 when it returns no pages or takes over MAX seconds (default 10).
# Usage: ./probe_pages.sh [SourceName]   (default AllManga; 971debc8)
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")"
name="${1:-AllManga}"
q() { printf '%s' "$1" >"${TMPDIR:-/tmp}/probe_q.graphql"; GQL_LOCAL=1 ./gql.sh "${TMPDIR:-/tmp}/probe_q.graphql"; }
src=$(q '{sources{nodes{id name}}}' | jq -r --arg n "${name}" '.data.sources.nodes[]|select(.name==$n)|.id' | head -1)
mid=$(q "mutation{fetchSourceManga(input:{source:\"${src}\",type:POPULAR,page:1}){mangas{id}}}" | jq -r '.data.fetchSourceManga.mangas[0].id')
ch=$(q "mutation{fetchChapters(input:{mangaId:${mid}}){chapters{id}}}" | jq -r '.data.fetchChapters.chapters[0].id')
s=$(date +%s.%N)
n=$(q "mutation{fetchChapterPages(input:{chapterId:${ch}}){pages}}" | jq -r '.data.fetchChapterPages.pages|length')
e=$(date +%s.%N)
t=$(echo "$e - $s" | bc)
echo "${name} fetchChapterPages: ${n} pages in ${t} s"
[[ ${n} -gt 0 ]] && (($(echo "${t} < ${MAX:-10}" | bc)))
