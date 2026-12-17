/* The host side's Mach plumbing for wine-mac-builds' app-embedded protocol, version 1.
 *
 * app_embedded_protocol.h is the protocol's header, copied from wine-mac-builds'
 * docs/app-embedded-protocol.h byte for byte: update it by copying the file again, never by
 * editing it. This file adds what Swift can't do neatly: sending and receiving one
 * message (a header, an optional port descriptor, the kind and serial, the payload), the
 * bootstrap service, the sender's audit token and a process's executable.
 *
 * Whatever a received message brings is destroyed (mach_msg_destroy) on every path, its
 * reply right included, except the one right handed out in `port`: a driver can leave no
 * names behind in the host. A dead-name notification is honoured only when the kernel sent
 * it for the connection's own driver port; anyone can send a message with that msgh_id.
 *
 * Sources/WineHostKit/WineHostKit.docc/HostMode.md § "A program's windows in the app's own" */

#ifndef WINE_HOST_PROTOCOL_H
#define WINE_HOST_PROTOCOL_H

#include <mach/mach.h>
#include <stdint.h>
#include <sys/types.h>

#include "app_embedded_protocol.h"

/* The largest payload either side sends: the IME key's reply, with its header room. */
#define WMH_PAYLOAD_MAX 4096u

/* No timeout: block until a message comes. */
#define WMH_WAIT_FOREVER UINT32_MAX

/* What one received message was. */
struct wmh_received {
    uint32_t     is_protocol;   /* nonzero: msgh_id is WMH_MSG_ID, kind and serial are set */
    uint32_t     msgh_id;
    uint32_t     kind;
    uint32_t     serial;
    uint32_t     payload_size;  /* bytes after struct wmh_header, as sent (may exceed capacity) */
    mach_port_t  port;          /* the first port descriptor's name, or MACH_PORT_NULL */
    mach_port_t  dead_name;     /* a dead-name notification's port, or MACH_PORT_NULL */
    pid_t        sender_pid;    /* from the audit trailer */
    uid_t        sender_euid;
    audit_token_t sender_token; /* the audit trailer's token, for its executable */
};

/* A receive right with a send right of the same name. */
kern_return_t wmh_port_make(mach_port_t *port);
/* Drops the receive right (and any send right) of a port made here or checked in. */
void wmh_port_destroy(mach_port_t port);
/* Drops one send right. */
void wmh_port_release(mach_port_t port);

/* Checks a bootstrap service in (the host) or looks one up (a driver, in tests). */
kern_return_t wmh_check_in(const char *name, mach_port_t *port);
kern_return_t wmh_look_up(const char *name, mach_port_t *port);

/* Asks for a dead-name notification on `watched` (a send right) sent to `notify`, at once
 * if it's already dead (sync). Anything but KERN_SUCCESS: no notification will come. */
kern_return_t wmh_notify_dead_name(mach_port_t watched, mach_port_t notify);

/* Sends one message to `destination`: kind, serial, `size` bytes of payload, and `port`
 * with `disposition` (MACH_MSG_TYPE_COPY_SEND, MOVE_SEND, MAKE_SEND) as its one descriptor
 * unless MACH_PORT_NULL. `timeout_ms` bounds the send; WMH_WAIT_FOREVER doesn't. */
kern_return_t wmh_send(mach_port_t destination, uint32_t kind, uint32_t serial,
                       const void *payload, uint32_t size, mach_port_t port,
                       mach_msg_type_name_t disposition, uint32_t timeout_ms);

/* Receives one message on `port`, waiting up to `timeout_ms` (0: don't wait). Copies up to
 * `capacity` bytes of its payload into `payload`, zeroing the rest of `capacity`. The first
 * port descriptor's right is the caller's to keep or release; everything else the message
 * brought is destroyed. A message whose descriptors aren't all port descriptors carrying a
 * send right (MACH_MSG_TYPE_PORT_SEND) is destroyed whole (KERN_INVALID_RIGHT).
 *
 * `driver` is the connection's driver port, whose dead-name notification ends it, or
 * MACH_PORT_NULL on the service's port: a notification is honoured (`dead_name` set, its
 * reference to the dead name dropped) only if it's the kernel's (audit pid 0, the kernel's
 * security token), not complex, of its exact size and names `driver`; any other is
 * destroyed (KERN_FAILURE). */
kern_return_t wmh_receive(mach_port_t port, mach_port_t driver, uint32_t timeout_ms,
                          void *payload, uint32_t capacity, struct wmh_received *out);

/* The executable of the process an audit token names, as proc_pidpath_audittoken gives it
 * (so a pid reused since the message was sent finds nothing): the length, or 0. */
int wmh_process_path(audit_token_t *token, char *buffer, uint32_t size);
/* This process's own executable: the length, or 0. */
int wmh_own_process_path(char *buffer, uint32_t size);

#endif /* WINE_HOST_PROTOCOL_H */
