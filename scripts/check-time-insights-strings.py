#!/usr/bin/env python3
"""检查时间洞察的中文键、英文翻译和插值占位符是否齐全。"""
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def literal(source, start):
    result = []
    interpolated = False
    i = start
    while i < len(source):
        char = source[i]
        if char == '"':
            value = ''.join(result)
            return value, i + 1, interpolated
        if char == '\\' and i + 1 < len(source):
            next_char = source[i + 1]
            if next_char == '(':
                interpolated = True
                result.append('\x00')
                depth = 1
                i += 2
                while i < len(source) and depth:
                    if source[i] == '"':
                        _, i, _ = literal(source, i + 1)
                        continue
                    if source[i] == '(':
                        depth += 1
                    elif source[i] == ')':
                        depth -= 1
                    i += 1
                continue
            result.append({'n': '\n', 'r': '\r', 't': '\t'}.get(next_char, next_char))
            i += 2
            continue
        result.append(char)
        i += 1
    raise ValueError('Unterminated Swift string')


def keys(source):
    for match in re.finditer(r'\b(?:tr|Text)\s*\(\s*"', source):
        key, end, interpolated = literal(source, match.end())
        if not re.search(r'[\u4e00-\u9fff]', key):
            continue
        if interpolated:
            key = key.replace('%', '%%').replace('\x00', '%@')
        context = re.match(r'\s*,\s*context:\s*"([^"\n]+)"', source[end:])
        if context:
            key += ' (' + context[1] + ')'
        yield key


def main():
    # 自检覆盖嵌套表达式、转义引号、中文 Text 和上下文键。
    assert list(keys('tr("标题 \\(app.name)")')) == ['标题 %@']
    assert list(keys('tr("进度 50% \\(choose(1, "中文"))")')) == ['进度 50%% %@']
    assert list(keys('Text("历史")')) == ['历史']
    assert list(keys('tr("开发", context: "category")')) == ['开发 (category)']
    catalog = json.loads((ROOT / 'Resources/Localization/Localizable.xcstrings').read_text())['strings']
    missing = []
    seen = set()
    files = sorted((ROOT / 'Sources').rglob('*TimeInsights*.swift'))
    for path in files:
        for key in keys(path.read_text()):
            seen.add(key)
            entry = catalog.get(key)
            english = (entry or {}).get('localizations', {}).get('en', {}).get('stringUnit', {}).get('value')
            if entry is None or not english:
                missing.append((str(path.relative_to(ROOT)), key))
    for path, key in missing:
        print(f'{path}: missing English: {key}')
    print(f'Time Insights: {len(seen)} keys in {len(files)} files, {len(missing)} missing.')
    return bool(missing)


if __name__ == '__main__':
    sys.exit(main())
