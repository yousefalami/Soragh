# Ketab OCR model

Reads one line of printed Persian at a time. Made by Nima Akbarzadeh ([@iw4p](https://github.com/iw4p)) and licensed under
the [Apache License 2.0](LICENSE), not under Soragh's own license, the GPL. The model files here are unchanged.

When Soragh is built, `fixed.py` makes eight copies of the description, each for one width of the line picture. The network and
its weights stay the same. The model as it is crashes macOS 26 when it runs on the processor.

- Project: https://github.com/iw4p/ketab-ocr
- Files: https://huggingface.co/iw4p/ketab-ocr, revision `0aad2d7444c142b433e19ddf7c2f62520db8bd1b` (model v10)
- SHA-256 of `weight.bin`: `169635ee665d2f99efe9e507f5b303d010bf20868173edb1bfd8a6ea858d458c`
- SHA-256 of `model.mlmodel`: `5f30df84929559b5f09693bf21050aac6aa3945b792d0cfb47aa1e55e488e8be`
