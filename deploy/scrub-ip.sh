#!/usr/bin/env bash
# git filter-branch --tree-filter 用：把工作树中所有文本文件里的真实 IP 替换掉
set +e
files=$(grep -rl --binary-files=without-match '43\.172\.91\.67' . 2>/dev/null | grep -v '^\./\.git/')
[ -z "$files" ] && exit 0
echo "$files" | while IFS= read -r f; do
    [ -f "$f" ] && sed -i 's/43\.172\.91\.67/127.0.0.1/g' "$f"
done
exit 0