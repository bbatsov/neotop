#include <sys/ioctl.h>
#include <caml/mlvalues.h>
#include <caml/alloc.h>

/* The terminal's rows and columns, both 0 when it isn't one. */
CAMLprim value neotop_terminal_size(value fd)
{
  struct winsize ws;
  value size;
  if (ioctl(Int_val(fd), TIOCGWINSZ, &ws) != 0) {
    ws.ws_row = 0;
    ws.ws_col = 0;
  }
  size = caml_alloc_tuple(2);
  Field(size, 0) = Val_int(ws.ws_row);
  Field(size, 1) = Val_int(ws.ws_col);
  return size;
}
