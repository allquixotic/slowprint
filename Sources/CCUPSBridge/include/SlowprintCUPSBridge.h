#ifndef SLOWPRINT_CUPS_BRIDGE_H
#define SLOWPRINT_CUPS_BRIDGE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    char *identifier;
    char *name;
    char *display_name;
    char *uri;
    char *make_and_model;
    int is_default;
} SPPrinter;

typedef struct {
    size_t count;
    SPPrinter *items;
} SPPrinterList;

typedef struct {
    char *name;
    size_t value_count;
    char **values;
    char **labels;
    char *default_value;
} SPCapability;

typedef struct {
    size_t count;
    SPCapability *items;
} SPCapabilityList;

typedef struct {
    char *ppd_name;
    char *display_name;
    int width;
    int length;
    int bottom;
    int left;
    int right;
    int top;
    int is_default;
} SPMedia;

typedef struct {
    size_t count;
    SPMedia *items;
} SPMediaList;

const char *sp_cups_runtime_version(void);
int sp_copy_printers(SPPrinterList *output, char **error_message);
void sp_free_printers(SPPrinterList *list);

int sp_copy_capabilities(
    const char *printer_identifier,
    const char *const *option_names,
    size_t option_count,
    SPCapabilityList *output,
    char **error_message
);
void sp_free_capabilities(SPCapabilityList *list);

int sp_copy_media(
    const char *printer_identifier,
    SPMediaList *output,
    char **error_message
);
void sp_free_media(SPMediaList *list);

int sp_submit_pdf(
    const char *printer_identifier,
    const char *title,
    const uint8_t *pdf_bytes,
    size_t pdf_length,
    const char *const *option_names,
    const char *const *option_values,
    size_t option_count,
    int *job_id,
    char **error_message
);

int sp_job_state(
    const char *printer_identifier,
    int job_id,
    int *state,
    char **error_message
);

int sp_cancel_job(
    const char *printer_identifier,
    int job_id,
    char **error_message
);

int sp_ensure_local_printer(
    const char *printer_name,
    const char *device_uri,
    const char *ppd_path,
    char **error_message
);
int sp_remove_owned_local_printer(
    const char *printer_name,
    char **error_message
);

void sp_free_error(char *error_message);

#ifdef __cplusplus
}
#endif

#endif
