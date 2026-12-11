# Viewable files

Files under `~/Software` are served over HTTP by `artifacts` (dotfiles), so the user can open them in a browser: on
this machine, and on their other machines or phone where it is opened to the network. Whenever you create or update
a file meant to be looked at (HTML, Markdown, images, PDFs, reports, plots), run `artifacts url <path>` and give the
user the URL it prints, as well as the path. Hidden paths (any part starting with `.`) are not served: write
viewable files elsewhere.
