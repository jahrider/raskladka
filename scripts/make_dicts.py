#!/usr/bin/env python3
"""Собирает словари Resources/Dictionaries/{ru,en}.tsv (слово<TAB>частота).

Источники:
  * частотные списки FrequencyWords (OpenSubtitles 2018), github.com/hermitdave/FrequencyWords
    — content/2018/ru/ru_full.txt и content/2018/en/en_full.txt;
  * для чистки английского — списки SCOWL (пакеты Ubuntu wamerican-large и wbritish-large).

Запуск:
  python3 scripts/make_dicts.py <папка с ru_full.txt и en_full.txt> [scowl-файлы…]
"""
import os
import re
import sys

MIN_COUNT = 30          # слово должно встретиться в корпусе хотя бы столько раз
EN_KEEP = 200           # длинные английские слова вне SCOWL оставляем, если они частые
EXTRA_COUNT = 2000      # условная частота для слов из ручных списков ниже

RU_RE = re.compile(r'^[а-яё]+$')
EN_RE = re.compile(r"^[a-z]+('[a-z]+)?$")
SINGLE = {'ru': set('авикосуя'), 'en': set('ai')}

# Слова, которых нет (или мало) в субтитрах, но которые постоянно набирают.
EXTRA = {
    'en': '''ok tv mr mrs ms http https www url html css js ts tsx jsx py sql db api ui ux ssh npm npx
    git github gitlab json yaml yml xml csv tsv pdf jpg jpeg png gif svg zip md txt xlsx docx pptx crm erp
    seo smm cd ls rm mv cp sudo brew vim nano grep curl wget docker kubectl iphone ipad ios macos xcode
    swift kotlin java php ruby rust golang bun vite react vue node yarn pnpm webpack eslint gmail google
    yandex telegram whatsapp viber zoom slack notion figma jira wifi usb hdmi bluetooth asap btw faq lol
    omg imho wtf afaik fyi tbh idk app apps dev prod qa ci env config localhost readme src lib bin etc tmp
    var usr chmod chown mkdir rmdir ifconfig ping ssl tls dns vpn ip tcp udp cpu gpu ram ssd hdd os ai gpt
    llm claude chatgpt openai anthropic ghcr caddy nginx redis postgres mysql sqlite utc gmt pm am tz'''.split(),
    'ru': '''спс пжлст плз пасиб норм ок окей мб кст кста щас сёдня седня чё чо ничё прив хз лол кек имхо збс
    тг вк инст ватсап телега ютуб'''.split(),
}


def norm(lang, w):
    w = w.lower()
    return w.replace('ё', 'е') if lang == 'ru' else w


def load_scowl(paths):
    words = set()
    for p in paths:
        with open(p, encoding='utf-8', errors='ignore') as f:
            words.update(line.strip().lower() for line in f)
    return words


def build(lang, src_dir, scowl):
    rx = RU_RE if lang == 'ru' else EN_RE
    words = {}
    with open(os.path.join(src_dir, f'{lang}_full.txt'), encoding='utf-8') as f:
        for line in f:
            parts = line.split()
            if len(parts) != 2:
                continue
            w, c = parts[0], int(parts[1])
            if c < MIN_COUNT or not rx.match(w):
                continue
            w = norm(lang, w)
            if len(w) == 1 and w not in SINGLE[lang]:
                continue
            words.setdefault(w, c)
    if lang == 'en':
        words = {w: c for w, c in words.items() if w in scowl or (len(w) >= 4 and c >= EN_KEEP)}
    for w in EXTRA[lang]:
        words.setdefault(norm(lang, w), EXTRA_COUNT)
    return words


def main():
    src = sys.argv[1]
    scowl = load_scowl(sys.argv[2:] or ['/usr/share/dict/american-english-large',
                                         '/usr/share/dict/british-english-large'])
    out_dir = os.path.join(os.path.dirname(__file__), '..', 'Resources', 'Dictionaries')
    for lang in ('ru', 'en'):
        words = build(lang, src, scowl)
        path = os.path.join(out_dir, f'{lang}.tsv')
        with open(path, 'w', encoding='utf-8') as f:
            for w, c in sorted(words.items(), key=lambda x: (-x[1], x[0])):
                f.write(f'{w}\t{c}\n')
        print(lang, len(words), 'слов →', os.path.normpath(path))


if __name__ == '__main__':
    main()
