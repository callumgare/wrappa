/* The host side's Mach plumbing for the app-embedded protocol: see WineHostProtocol.h. */

#include "WineHostProtocol.h"

#include <bsm/libbsm.h>
#include <libproc.h>
#include <mach/notify.h>
#include <servers/bootstrap.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

/* What a message holds before its payload, at most: the header, one port descriptor and
 * the protocol's own header. */
struct wmh_prefix {
    mach_msg_header_t          header;
    mach_msg_body_t            body;
    mach_msg_port_descriptor_t port;
};

#define WMH_RECEIVE_SIZE \
    (sizeof(mach_msg_header_t) + sizeof(mach_msg_body_t) + 4 * sizeof(mach_msg_port_descriptor_t) + \
     sizeof(struct wmh_header) + WMH_PAYLOAD_MAX + sizeof(mach_msg_audit_trailer_t) + 64)

kern_return_t wmh_port_make(mach_port_t *port) {
    kern_return_t kr = mach_port_allocate(mach_task_self(), MACH_PORT_RIGHT_RECEIVE, port);
    if (kr != KERN_SUCCESS) return kr;
    kr = mach_port_insert_right(mach_task_self(), *port, *port, MACH_MSG_TYPE_MAKE_SEND);
    if (kr != KERN_SUCCESS) {
        mach_port_mod_refs(mach_task_self(), *port, MACH_PORT_RIGHT_RECEIVE, -1);
        *port = MACH_PORT_NULL;
    }
    return kr;
}

void wmh_port_destroy(mach_port_t port) {
    if (port == MACH_PORT_NULL) return;
    mach_port_mod_refs(mach_task_self(), port, MACH_PORT_RIGHT_RECEIVE, -1);
    mach_port_type_t type = 0;
    if (mach_port_type(mach_task_self(), port, &type) == KERN_SUCCESS &&
        (type & (MACH_PORT_TYPE_SEND | MACH_PORT_TYPE_DEAD_NAME)))
        mach_port_deallocate(mach_task_self(), port);
}

void wmh_port_release(mach_port_t port) {
    if (port != MACH_PORT_NULL) mach_port_deallocate(mach_task_self(), port);
}

kern_return_t wmh_check_in(const char *name, mach_port_t *port) {
    return bootstrap_check_in(bootstrap_port, name, port);
}

kern_return_t wmh_look_up(const char *name, mach_port_t *port) {
    return bootstrap_look_up(bootstrap_port, name, port);
}

kern_return_t wmh_notify_dead_name(mach_port_t watched, mach_port_t notify) {
    mach_port_t previous = MACH_PORT_NULL;
    kern_return_t kr = mach_port_request_notification(
        mach_task_self(), watched, MACH_NOTIFY_DEAD_NAME, 1, notify,
        MACH_MSG_TYPE_MAKE_SEND_ONCE, &previous);
    if (kr == KERN_SUCCESS && previous != MACH_PORT_NULL)
        mach_port_deallocate(mach_task_self(), previous);
    return kr;
}

kern_return_t wmh_send(mach_port_t destination, uint32_t kind, uint32_t serial,
                       const void *payload, uint32_t size, mach_port_t port,
                       mach_msg_type_name_t disposition, uint32_t timeout_ms) {
    if (size > WMH_PAYLOAD_MAX) return KERN_INVALID_ARGUMENT;
    uint8_t buffer[sizeof(struct wmh_prefix) + sizeof(struct wmh_header) + WMH_PAYLOAD_MAX];
    memset(buffer, 0, sizeof(buffer));
    mach_msg_header_t *header = (mach_msg_header_t *)buffer;
    size_t offset = sizeof(mach_msg_header_t);
    header->msgh_bits = MACH_MSGH_BITS(MACH_MSG_TYPE_COPY_SEND, 0);
    if (port != MACH_PORT_NULL) {
        header->msgh_bits |= MACH_MSGH_BITS_COMPLEX;
        mach_msg_body_t *body = (mach_msg_body_t *)(buffer + offset);
        body->msgh_descriptor_count = 1;
        offset += sizeof(mach_msg_body_t);
        mach_msg_port_descriptor_t *descriptor = (mach_msg_port_descriptor_t *)(buffer + offset);
        descriptor->name = port;
        descriptor->disposition = disposition;
        descriptor->type = MACH_MSG_PORT_DESCRIPTOR;
        offset += sizeof(mach_msg_port_descriptor_t);
    }
    struct wmh_header wmh = { kind, serial };
    memcpy(buffer + offset, &wmh, sizeof(wmh));
    offset += sizeof(wmh);
    if (size) memcpy(buffer + offset, payload, size);
    offset += size;
    offset = (offset + 3) & ~(size_t)3;
    header->msgh_size = (mach_msg_size_t)offset;
    header->msgh_remote_port = destination;
    header->msgh_local_port = MACH_PORT_NULL;
    header->msgh_id = WMH_MSG_ID;
    mach_msg_option_t options = MACH_SEND_MSG;
    mach_msg_timeout_t timeout = MACH_MSG_TIMEOUT_NONE;
    if (timeout_ms != WMH_WAIT_FOREVER) {
        options |= MACH_SEND_TIMEOUT;
        timeout = timeout_ms;
    }
    kern_return_t kr = mach_msg(header, options, header->msgh_size, 0, MACH_PORT_NULL, timeout,
                                MACH_PORT_NULL);
    /* A moved right that wasn't sent is still ours: give it back to nobody. */
    if (kr != KERN_SUCCESS && port != MACH_PORT_NULL && disposition == MACH_MSG_TYPE_MOVE_SEND &&
        (kr == MACH_SEND_TIMED_OUT || kr == MACH_SEND_INVALID_DEST))
        mach_port_deallocate(mach_task_self(), port);
    return kr;
}

/* Whether the kernel sent a message: its audit token's pid is 0 (kernel_task's) and its
 * security token the kernel's. Anyone may send a message with any msgh_id. */
static int wmh_from_kernel(const mach_msg_audit_trailer_t *trailer) {
    /* KERNEL_SECURITY_TOKEN itself isn't exported by libSystem. */
    static const security_token_t kernel = KERNEL_SECURITY_TOKEN_VALUE;
    return audit_token_to_pid(trailer->msgh_audit) == 0 &&
           memcmp(&trailer->msgh_sender, &kernel, sizeof(kernel)) == 0;
}

/* A dead-name notification honoured only when it is exactly what the kernel sends for the
 * driver's port: from the kernel, simple, of its exact size, naming `driver`. */
static int wmh_dead_name_is_genuine(const mach_msg_header_t *header,
                                    const mach_msg_audit_trailer_t *trailer, mach_port_t driver) {
    if (driver == MACH_PORT_NULL) return 0;
    if (header->msgh_bits & MACH_MSGH_BITS_COMPLEX) return 0;
    if (header->msgh_size !=
        sizeof(mach_dead_name_notification_t) - sizeof(mach_msg_format_0_trailer_t))
        return 0;
    if (!wmh_from_kernel(trailer)) return 0;
    return ((const mach_dead_name_notification_t *)header)->not_port == driver;
}

kern_return_t wmh_receive(mach_port_t port, mach_port_t driver, uint32_t timeout_ms,
                          void *payload, uint32_t capacity, struct wmh_received *out) {
    memset(out, 0, sizeof(*out));
    if (capacity) memset(payload, 0, capacity);
    uint8_t *buffer = calloc(1, WMH_RECEIVE_SIZE);
    if (!buffer) return KERN_RESOURCE_SHORTAGE;
    mach_msg_header_t *header = (mach_msg_header_t *)buffer;
    mach_msg_option_t options =
        MACH_RCV_MSG | MACH_RCV_TRAILER_TYPE(MACH_MSG_TRAILER_FORMAT_0) |
        MACH_RCV_TRAILER_ELEMENTS(MACH_RCV_TRAILER_AUDIT);
    mach_msg_timeout_t timeout = MACH_MSG_TIMEOUT_NONE;
    if (timeout_ms != WMH_WAIT_FOREVER) {
        options |= MACH_RCV_TIMEOUT;
        timeout = timeout_ms;
    }
    kern_return_t kr = mach_msg(header, options, 0,
                                (mach_msg_size_t)(WMH_RECEIVE_SIZE - 64), port, timeout,
                                MACH_PORT_NULL);
    if (kr != KERN_SUCCESS) {
        free(buffer);
        return kr;
    }
    out->msgh_id = (uint32_t)header->msgh_id;
    mach_msg_audit_trailer_t *trailer =
        (mach_msg_audit_trailer_t *)(buffer + round_msg(header->msgh_size));
    out->sender_token = trailer->msgh_audit;
    out->sender_pid = audit_token_to_pid(trailer->msgh_audit);
    out->sender_euid = audit_token_to_euid(trailer->msgh_audit);

    /* From here, every path ends in mach_msg_destroy: whatever the message brought (a reply
     * right, a voucher, descriptors) is ours, and only what's copied into `out` is kept. */
    if (header->msgh_id == MACH_NOTIFY_DEAD_NAME) {
        if (!wmh_dead_name_is_genuine(header, trailer, driver)) {
            mach_msg_destroy(header);
            free(buffer);
            return KERN_FAILURE;
        }
        out->dead_name = driver;
        /* The notice carries a reference of its own to the dead name. */
        mach_port_deallocate(mach_task_self(), driver);
        mach_msg_destroy(header);
        free(buffer);
        return KERN_SUCCESS;
    }
    if (header->msgh_id != WMH_MSG_ID) {
        mach_msg_destroy(header);
        free(buffer);
        return KERN_SUCCESS;
    }

    size_t offset = sizeof(mach_msg_header_t);
    mach_msg_port_descriptor_t *first = NULL;
    if (header->msgh_bits & MACH_MSGH_BITS_COMPLEX) {
        mach_msg_body_t *body = (mach_msg_body_t *)(buffer + offset);
        offset += sizeof(mach_msg_body_t);
        mach_msg_size_t count = body->msgh_descriptor_count;
        /* Only port descriptors carrying a send right are in the protocol: anything else
         * (another descriptor, a receive or send-once right) is refused whole. */
        int valid = count <= 4 &&
                    offset + count * sizeof(mach_msg_port_descriptor_t) <= header->msgh_size;
        for (mach_msg_size_t i = 0; valid && i < count; i++) {
            mach_msg_port_descriptor_t *descriptor =
                (mach_msg_port_descriptor_t *)(buffer + offset + i * sizeof(*descriptor));
            if (descriptor->type != MACH_MSG_PORT_DESCRIPTOR ||
                (descriptor->name != MACH_PORT_NULL &&
                 descriptor->disposition != MACH_MSG_TYPE_PORT_SEND))
                valid = 0;
        }
        if (!valid) {
            mach_msg_destroy(header);
            free(buffer);
            return KERN_INVALID_RIGHT;
        }
        if (count > 0) first = (mach_msg_port_descriptor_t *)(buffer + offset);
        offset += count * sizeof(mach_msg_port_descriptor_t);
    }
    if (header->msgh_size < offset + sizeof(struct wmh_header)) {
        mach_msg_destroy(header);
        free(buffer);
        return KERN_INVALID_ARGUMENT;
    }
    struct wmh_header wmh;
    memcpy(&wmh, buffer + offset, sizeof(wmh));
    offset += sizeof(wmh);
    out->is_protocol = 1;
    out->kind = wmh.kind;
    out->serial = wmh.serial;
    out->payload_size = (uint32_t)(header->msgh_size - offset);
    uint32_t copied = out->payload_size < capacity ? out->payload_size : capacity;
    if (copied) memcpy(payload, buffer + offset, copied);
    /* The first descriptor's right is the caller's: taken out of the message before the
     * rest is destroyed. */
    if (first) {
        out->port = first->name;
        first->name = MACH_PORT_NULL;
    }
    mach_msg_destroy(header);
    free(buffer);
    return KERN_SUCCESS;
}

int wmh_process_path(audit_token_t *token, char *buffer, uint32_t size) {
    return proc_pidpath_audittoken(token, buffer, size);
}

int wmh_own_process_path(char *buffer, uint32_t size) {
    return proc_pidpath(getpid(), buffer, size);
}
