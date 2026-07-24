#include "SlowprintCUPSBridge.h"

#include <cups/cups.h>
#include <cups/http.h>
#include <cups/ipp.h>
#include <stdlib.h>
#include <string.h>

#define SP_STRINGIFY_INNER(value) #value
#define SP_STRINGIFY(value) SP_STRINGIFY_INNER(value)

static void sp_set_error(char **error_message, const char *message) {
    if (error_message == NULL) {
        return;
    }
    free(*error_message);
    *error_message = strdup(message == NULL ? "Unknown CUPS error." : message);
}

static void sp_set_last_cups_error(char **error_message) {
    sp_set_error(error_message, cupsLastErrorString());
}

static cups_dest_t *sp_find_destination(
    const char *identifier,
    int destination_count,
    cups_dest_t *destinations
) {
    if (identifier == NULL) {
        return NULL;
    }
    const char *slash = strchr(identifier, '/');
    if (slash == NULL) {
        return cupsGetDest(identifier, NULL, destination_count, destinations);
    }

    size_t name_length = (size_t)(slash - identifier);
    char *name = strndup(identifier, name_length);
    if (name == NULL) {
        return NULL;
    }
    cups_dest_t *destination = cupsGetDest(
        name,
        slash + 1,
        destination_count,
        destinations
    );
    free(name);
    return destination;
}

static char *sp_destination_identifier(const cups_dest_t *destination) {
    if (destination->instance == NULL) {
        return strdup(destination->name);
    }
    size_t length = strlen(destination->name) + strlen(destination->instance) + 2;
    char *identifier = calloc(length, 1);
    if (identifier != NULL) {
        snprintf(
            identifier,
            length,
            "%s/%s",
            destination->name,
            destination->instance
        );
    }
    return identifier;
}

static char *sp_copy_option(
    const cups_dest_t *destination,
    const char *name,
    const char *fallback
) {
    const char *value = cupsGetOption(
        name,
        destination->num_options,
        destination->options
    );
    return strdup(value == NULL ? fallback : value);
}

static char *sp_copy_ipp_value(ipp_attribute_t *attribute, int index) {
    if (attribute == NULL) {
        return NULL;
    }
    ipp_tag_t tag = ippGetValueTag(attribute);
    if (tag == IPP_TAG_INTEGER || tag == IPP_TAG_ENUM) {
        char buffer[32];
        snprintf(buffer, sizeof(buffer), "%d", ippGetInteger(attribute, index));
        return strdup(buffer);
    }
    if (tag == IPP_TAG_BOOLEAN) {
        return strdup(ippGetBoolean(attribute, index) ? "true" : "false");
    }
    if (tag == IPP_TAG_RANGE) {
        int upper = 0;
        int lower = ippGetRange(attribute, index, &upper);
        char buffer[64];
        snprintf(buffer, sizeof(buffer), "%d-%d", lower, upper);
        return strdup(buffer);
    }

    const char *value = ippGetString(attribute, index, NULL);
    return value == NULL ? NULL : strdup(value);
}

static http_t *sp_connect(
    cups_dest_t *destination,
    char *resource,
    size_t resource_size,
    char **error_message
) {
    /*
     * Connect through the scheduler so configured USB, legacy driver, shared,
     * and IPP queues all work. DEVICE would bypass the queue and only supports
     * directly reachable IPP printers.
     */
    http_t *http = cupsConnectDest(
        destination,
        CUPS_DEST_FLAGS_NONE,
        30000,
        NULL,
        resource,
        resource_size,
        NULL,
        NULL
    );
    if (http == NULL) {
        sp_set_last_cups_error(error_message);
    }
    return http;
}

const char *sp_cups_runtime_version(void) {
    return SP_STRINGIFY(CUPS_VERSION_MAJOR) "." SP_STRINGIFY(CUPS_VERSION_MINOR)
        "." SP_STRINGIFY(CUPS_VERSION_PATCH);
}

int sp_copy_printers(SPPrinterList *output, char **error_message) {
    if (output == NULL) {
        sp_set_error(error_message, "Printer output pointer is null.");
        return 0;
    }
    output->count = 0;
    output->items = NULL;

    cups_dest_t *destinations = NULL;
    int count = cupsGetDests(&destinations);
    if (count < 0) {
        sp_set_last_cups_error(error_message);
        return 0;
    }
    if (count == 0) {
        cupsFreeDests(count, destinations);
        return 1;
    }

    SPPrinter *items = calloc((size_t)count, sizeof(SPPrinter));
    if (items == NULL) {
        cupsFreeDests(count, destinations);
        sp_set_error(error_message, "Could not allocate printer list.");
        return 0;
    }

    for (int index = 0; index < count; index++) {
        cups_dest_t *destination = &destinations[index];
        SPPrinter *printer = &items[index];
        printer->identifier = sp_destination_identifier(destination);
        printer->name = strdup(destination->name);
        printer->display_name = sp_copy_option(
            destination,
            "printer-info",
            destination->name
        );
        printer->uri = sp_copy_option(destination, "device-uri", "");
        printer->make_and_model = sp_copy_option(
            destination,
            "printer-make-and-model",
            ""
        );
        printer->is_default = destination->is_default;
    }

    cupsFreeDests(count, destinations);
    output->count = (size_t)count;
    output->items = items;
    return 1;
}

int sp_ensure_local_printer(
    const char *printer_name,
    const char *device_uri,
    char **error_message
) {
    if (
        printer_name == NULL || printer_name[0] == '\0'
        || device_uri == NULL || device_uri[0] == '\0'
    ) {
        sp_set_error(error_message, "Printer name and device URI are required.");
        return 0;
    }

    /*
     * CUPS-Create-Local-Printer cannot replace an existing queue. Treat the
     * exact queue as success so every launch can safely ensure registration.
     */
    cups_dest_t *existing = cupsGetNamedDest(
        CUPS_HTTP_DEFAULT,
        printer_name,
        NULL
    );
    if (existing != NULL) {
        const char *existing_uri = cupsGetOption(
            "device-uri",
            existing->num_options,
            existing->options
        );
        int matches = existing_uri != NULL && strcmp(existing_uri, device_uri) == 0;
        cupsFreeDests(1, existing);
        if (matches) {
            return 1;
        }

        char message[1024];
        snprintf(
            message,
            sizeof(message),
            "A printer named \"%s\" already exists with a different address. "
            "Remove that printer in System Settings, then restart slowprint.",
            printer_name
        );
        sp_set_error(error_message, message);
        return 0;
    }

    ipp_t *request = ippNewRequest(IPP_OP_CUPS_CREATE_LOCAL_PRINTER);
    if (request == NULL) {
        sp_set_error(error_message, "Could not allocate the CUPS registration request.");
        return 0;
    }

    ippAddString(
        request,
        IPP_TAG_OPERATION,
        IPP_TAG_URI,
        "printer-uri",
        NULL,
        "ipp://localhost:631/"
    );
    ippAddString(
        request,
        IPP_TAG_OPERATION,
        IPP_TAG_NAME,
        "requesting-user-name",
        NULL,
        cupsUser()
    );
    ippAddString(
        request,
        IPP_TAG_PRINTER,
        IPP_TAG_NAME,
        "printer-name",
        NULL,
        printer_name
    );
    ippAddString(
        request,
        IPP_TAG_PRINTER,
        IPP_TAG_URI,
        "device-uri",
        NULL,
        device_uri
    );
    ippAddString(
        request,
        IPP_TAG_PRINTER,
        IPP_TAG_TEXT,
        "printer-info",
        NULL,
        "slowprint paced virtual printer"
    );

    /* cupsDoRequest consumes request, including failure paths. */
    ipp_t *response = cupsDoRequest(CUPS_HTTP_DEFAULT, request, "/");
    if (response == NULL) {
        sp_set_last_cups_error(error_message);
        return 0;
    }

    ipp_status_t status = ippGetStatusCode(response);
    if (status >= IPP_STATUS_ERROR_BAD_REQUEST) {
        const char *status_message = ippErrorString(status);
        sp_set_error(error_message, status_message);
        ippDelete(response);
        return 0;
    }

    ippDelete(response);
    return 1;
}

void sp_free_printers(SPPrinterList *list) {
    if (list == NULL || list->items == NULL) {
        return;
    }
    for (size_t index = 0; index < list->count; index++) {
        free(list->items[index].identifier);
        free(list->items[index].name);
        free(list->items[index].display_name);
        free(list->items[index].uri);
        free(list->items[index].make_and_model);
    }
    free(list->items);
    list->items = NULL;
    list->count = 0;
}

int sp_copy_capabilities(
    const char *printer_identifier,
    const char *const *option_names,
    size_t option_count,
    SPCapabilityList *output,
    char **error_message
) {
    if (output == NULL || option_names == NULL) {
        sp_set_error(error_message, "Capability arguments are null.");
        return 0;
    }
    output->count = 0;
    output->items = NULL;

    cups_dest_t *destinations = NULL;
    int destination_count = cupsGetDests(&destinations);
    cups_dest_t *destination = sp_find_destination(
        printer_identifier,
        destination_count,
        destinations
    );
    if (destination == NULL) {
        cupsFreeDests(destination_count, destinations);
        sp_set_error(error_message, "Printer destination was not found.");
        return 0;
    }

    char resource[1024];
    http_t *http = sp_connect(destination, resource, sizeof(resource), error_message);
    if (http == NULL) {
        cupsFreeDests(destination_count, destinations);
        return 0;
    }
    cups_dinfo_t *info = cupsCopyDestInfo(http, destination);
    if (info == NULL) {
        httpClose(http);
        cupsFreeDests(destination_count, destinations);
        sp_set_last_cups_error(error_message);
        return 0;
    }

    SPCapability *items = calloc(option_count, sizeof(SPCapability));
    if (items == NULL) {
        cupsFreeDestInfo(info);
        httpClose(http);
        cupsFreeDests(destination_count, destinations);
        sp_set_error(error_message, "Could not allocate capability list.");
        return 0;
    }

    for (size_t option_index = 0; option_index < option_count; option_index++) {
        const char *option = option_names[option_index];
        SPCapability *capability = &items[option_index];
        capability->name = strdup(option);

        ipp_attribute_t *supported = cupsFindDestSupported(
            http,
            destination,
            info,
            option
        );
        int value_count = supported == NULL ? 0 : ippGetCount(supported);
        if (value_count > 0) {
            capability->values = calloc((size_t)value_count, sizeof(char *));
            capability->labels = calloc((size_t)value_count, sizeof(char *));
            if (capability->values == NULL || capability->labels == NULL) {
                sp_free_capabilities(&(SPCapabilityList){
                    .count = option_count,
                    .items = items,
                });
                cupsFreeDestInfo(info);
                httpClose(http);
                cupsFreeDests(destination_count, destinations);
                sp_set_error(error_message, "Could not allocate capability values.");
                return 0;
            }
            capability->value_count = (size_t)value_count;
            for (int value_index = 0; value_index < value_count; value_index++) {
                char *value = sp_copy_ipp_value(supported, value_index);
                capability->values[value_index] = value;
                const char *localized = value == NULL
                    ? NULL
                    : cupsLocalizeDestValue(
                        http,
                        destination,
                        info,
                        option,
                        value
                    );
                capability->labels[value_index] = strdup(
                    localized == NULL ? (value == NULL ? "" : value) : localized
                );
            }
        }

        ipp_attribute_t *default_attribute = cupsFindDestDefault(
            http,
            destination,
            info,
            option
        );
        capability->default_value = sp_copy_ipp_value(default_attribute, 0);
        if (capability->default_value == NULL) {
            const char *fallback = cupsGetOption(
                option,
                destination->num_options,
                destination->options
            );
            capability->default_value = fallback == NULL ? NULL : strdup(fallback);
        }
    }

    cupsFreeDestInfo(info);
    httpClose(http);
    cupsFreeDests(destination_count, destinations);
    output->count = option_count;
    output->items = items;
    return 1;
}

void sp_free_capabilities(SPCapabilityList *list) {
    if (list == NULL || list->items == NULL) {
        return;
    }
    for (size_t index = 0; index < list->count; index++) {
        SPCapability *capability = &list->items[index];
        free(capability->name);
        free(capability->default_value);
        for (size_t value_index = 0;
             value_index < capability->value_count;
             value_index++) {
            free(capability->values[value_index]);
            free(capability->labels[value_index]);
        }
        free(capability->values);
        free(capability->labels);
    }
    free(list->items);
    list->items = NULL;
    list->count = 0;
}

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
) {
    if (pdf_bytes == NULL || pdf_length == 0 || job_id == NULL) {
        sp_set_error(error_message, "PDF submission arguments are invalid.");
        return 0;
    }

    cups_dest_t *destinations = NULL;
    int destination_count = cupsGetDests(&destinations);
    cups_dest_t *destination = sp_find_destination(
        printer_identifier,
        destination_count,
        destinations
    );
    if (destination == NULL) {
        cupsFreeDests(destination_count, destinations);
        sp_set_error(error_message, "Printer destination was not found.");
        return 0;
    }

    char resource[1024];
    http_t *http = sp_connect(destination, resource, sizeof(resource), error_message);
    if (http == NULL) {
        cupsFreeDests(destination_count, destinations);
        return 0;
    }
    cups_dinfo_t *info = cupsCopyDestInfo(http, destination);
    if (info == NULL) {
        httpClose(http);
        cupsFreeDests(destination_count, destinations);
        sp_set_last_cups_error(error_message);
        return 0;
    }

    cups_option_t *options = NULL;
    int option_total = 0;
    for (size_t index = 0; index < option_count; index++) {
        option_total = cupsAddOption(
            option_names[index],
            option_values[index],
            option_total,
            &options
        );
    }

    int created_job_id = 0;
    ipp_status_t status = cupsCreateDestJob(
        http,
        destination,
        info,
        &created_job_id,
        title == NULL ? "slowprint sheet" : title,
        option_total,
        options
    );
    if (status > IPP_STATUS_OK_EVENTS_COMPLETE) {
        cupsFreeOptions(option_total, options);
        cupsFreeDestInfo(info);
        httpClose(http);
        cupsFreeDests(destination_count, destinations);
        sp_set_last_cups_error(error_message);
        return 0;
    }

    http_status_t http_status = cupsStartDestDocument(
        http,
        destination,
        info,
        created_job_id,
        title == NULL ? "slowprint sheet" : title,
        CUPS_FORMAT_PDF,
        0,
        NULL,
        1
    );
    if (http_status != HTTP_STATUS_CONTINUE) {
        cupsCancelDestJob(http, destination, created_job_id);
        cupsFreeOptions(option_total, options);
        cupsFreeDestInfo(info);
        httpClose(http);
        cupsFreeDests(destination_count, destinations);
        sp_set_last_cups_error(error_message);
        return 0;
    }

    size_t offset = 0;
    while (offset < pdf_length) {
        size_t remaining = pdf_length - offset;
        size_t chunk = remaining > 1024 * 1024 ? 1024 * 1024 : remaining;
        http_status = cupsWriteRequestData(
            http,
            (const char *)(pdf_bytes + offset),
            chunk
        );
        if (http_status != HTTP_STATUS_CONTINUE) {
            cupsCancelDestJob(http, destination, created_job_id);
            cupsFreeOptions(option_total, options);
            cupsFreeDestInfo(info);
            httpClose(http);
            cupsFreeDests(destination_count, destinations);
            sp_set_last_cups_error(error_message);
            return 0;
        }
        offset += chunk;
    }

    status = cupsFinishDestDocument(http, destination, info);
    cupsFreeOptions(option_total, options);
    cupsFreeDestInfo(info);
    httpClose(http);
    cupsFreeDests(destination_count, destinations);
    if (status > IPP_STATUS_OK_EVENTS_COMPLETE) {
        sp_set_last_cups_error(error_message);
        return 0;
    }
    *job_id = created_job_id;
    return 1;
}

int sp_job_state(
    const char *printer_identifier,
    int job_id,
    int *state,
    char **error_message
) {
    if (state == NULL) {
        sp_set_error(error_message, "Job state output pointer is null.");
        return 0;
    }
    cups_dest_t *destinations = NULL;
    int destination_count = cupsGetDests(&destinations);
    cups_dest_t *destination = sp_find_destination(
        printer_identifier,
        destination_count,
        destinations
    );
    if (destination == NULL) {
        cupsFreeDests(destination_count, destinations);
        sp_set_error(error_message, "Printer destination was not found.");
        return 0;
    }

    cups_job_t *jobs = NULL;
    int job_count = cupsGetJobs(
        &jobs,
        destination->name,
        0,
        CUPS_WHICHJOBS_ALL
    );
    if (job_count < 0) {
        cupsFreeDests(destination_count, destinations);
        sp_set_last_cups_error(error_message);
        return 0;
    }

    *state = IPP_JSTATE_COMPLETED;
    for (int index = 0; index < job_count; index++) {
        if (jobs[index].id == job_id) {
            *state = jobs[index].state;
            break;
        }
    }
    cupsFreeJobs(job_count, jobs);
    cupsFreeDests(destination_count, destinations);
    return 1;
}

int sp_cancel_job(
    const char *printer_identifier,
    int job_id,
    char **error_message
) {
    cups_dest_t *destinations = NULL;
    int destination_count = cupsGetDests(&destinations);
    cups_dest_t *destination = sp_find_destination(
        printer_identifier,
        destination_count,
        destinations
    );
    if (destination == NULL) {
        cupsFreeDests(destination_count, destinations);
        sp_set_error(error_message, "Printer destination was not found.");
        return 0;
    }

    char resource[1024];
    http_t *http = sp_connect(destination, resource, sizeof(resource), error_message);
    if (http == NULL) {
        cupsFreeDests(destination_count, destinations);
        return 0;
    }
    ipp_status_t status = cupsCancelDestJob(http, destination, job_id);
    httpClose(http);
    cupsFreeDests(destination_count, destinations);
    if (status > IPP_STATUS_OK_EVENTS_COMPLETE) {
        sp_set_last_cups_error(error_message);
        return 0;
    }
    return 1;
}

void sp_free_error(char *error_message) {
    free(error_message);
}
