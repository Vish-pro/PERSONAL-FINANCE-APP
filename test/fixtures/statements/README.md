# Statement fixtures

Made-up statements for the import tests. Every name, account number,
reference and amount here is invented; none of it is real data.

- `hdfc_sample.csv`, `sbi_sample.csv`: written by hand in the two banks' layouts.
- `.xlsx` / `.xls`: the CSVs converted with LibreOffice
  (`soffice --headless --convert-to xlsx hdfc_sample.csv`, same for `xls`).
- `hdfc_sample_pdf_words.json`: the words, with their boxes, of a PDF made
  from `hdfc_sample.csv` (an HTML table printed to PDF by LibreOffice, read
  with `pdftotext -bbox`). Each entry is `[text, left, top, right, bottom,
  page]` in PDF points, with `top` above `bottom`.
