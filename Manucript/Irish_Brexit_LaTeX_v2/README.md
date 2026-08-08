# Irish Brexit manuscript LaTeX folder

The main file is `paper.tex`.

Compile from this folder with

```bash
latexmk -pdf -interaction=nonstopmode -halt-on-error paper.tex
```

The folder is self-contained. Keep the directory structure unchanged because
`paper.tex` reads figures from `figures` and generated tables from
`analysis/results`. The bibliography used by the manuscript is
`references_compile.bib`. The unsanitised reference database is retained as
`references.bib` for editing.

The `rmd` folder contains the three v2 R Markdown analysis files. Their source
data are in `data`. The Python diagnostic reconstruction is in `analysis`.

The packaged source was compiled successfully with pdfLaTeX, BibTeX, and
latexmk before delivery. The included `paper.pdf` is the resulting 33-page
document.
