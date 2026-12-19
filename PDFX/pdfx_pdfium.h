#ifndef PDFX_PDFIUM_H
#define PDFX_PDFIUM_H

#include "fpdfview.h"
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

// Saves a PDFium document to a malloc'd buffer. The caller owns the buffer and
// must release it with pdfx_free_memory().
int pdfx_save_to_memory(FPDF_DOCUMENT doc, unsigned char** out_data, size_t* out_size);
void pdfx_free_memory(void* ptr);

#ifdef __cplusplus
}
#endif

#endif
