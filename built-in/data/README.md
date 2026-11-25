# Third-party data

## ordinary-en.txt, ordinary-fr.txt

The words `term_judge_ordinary_leave` treats as ordinary. Built by
`scripts/build-ordinary-words.py` from [wordfreq](https://github.com/rspeer/wordfreq)
3.1.1 by Robyn Speer: every word with a Zipf frequency of 3.0 or more in that
language.

These two lists are not under the app's GPL-3.0. They are derived from
wordfreq's data, which is licensed under
[CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/), and are
shared under the same licence. The changes: words kept by frequency, words with
a digit or no letter dropped, sorted, one per line.

wordfreq's data comes from Google Books Ngrams
(<http://books.google.com/ngrams>), the Leeds Internet Corpus (University of
Leeds Centre for Translation Studies), Wikipedia, ParaCrawl, OPUS
OpenSubtitles 2018 (from the OpenSubtitles project,
<http://www.opensubtitles.org/>), the SUBTLEX word lists by Marc Brysbaert et
al. (freely available at <http://crr.ugent.be/programs-data/subtitle-frequencies>),
and word counts from the Twitter streaming API.

Speer, R. (2022). rspeer/wordfreq: v3.0 (v3.0.2). Zenodo.
<https://doi.org/10.5281/zenodo.7199437>
