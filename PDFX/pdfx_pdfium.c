#include "pdfx_pdfium.h"
#include "fpdf_save.h"

#include <stdlib.h>
#include <string.h>

typedef struct {
  FPDF_FILEWRITE base;
  unsigned char* data;
  size_t size;
  size_t capacity;
} PDFXMemoryWriter;

static int pdfx_write_block(FPDF_FILEWRITE* self, const void* data, unsigned long size) {
  PDFXMemoryWriter* writer = (PDFXMemoryWriter*)self;
  size_t needed = writer->size + (size_t)size;
  if (needed > writer->capacity) {
    size_t new_capacity = writer->capacity == 0 ? 4096 : writer->capacity;
    while (new_capacity < needed) {
      new_capacity *= 2;
    }
    unsigned char* new_data = (unsigned char*)realloc(writer->data, new_capacity);
    if (new_data == NULL) {
      return 0;
    }
    writer->data = new_data;
    writer->capacity = new_capacity;
  }
  if (size > 0) {
    memcpy(writer->data + writer->size, data, (size_t)size);
  }
  writer->size += (size_t)size;
  return 1;
}

int pdfx_save_to_memory(FPDF_DOCUMENT doc, unsigned char** out_data, size_t* out_size) {
  PDFXMemoryWriter writer;
  memset(&writer, 0, sizeof(writer));
  writer.base.version = 1;
  writer.base.WriteBlock = pdfx_write_block;

  if (!FPDF_SaveAsCopy(doc, &writer.base, 0)) {
    free(writer.data);
    return 0;
  }
  *out_data = writer.data;
  *out_size = writer.size;
  return 1;
}

void pdfx_free_memory(void* ptr) {
  free(ptr);
}
