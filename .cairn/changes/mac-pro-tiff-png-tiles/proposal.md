## Why

Exporting all full-resolution tiles by invoking the single-region TIFF crop repeatedly reopens the input and pays startup and decode costs for every tile. Native libvips can export the entire grid from one open input.

## What changes

Add one opt-in PNG tile preset using the already installed libvips binary and up to sixteen workers on the two performance-core banks. Keep the one-region crop path and host settings unchanged.
