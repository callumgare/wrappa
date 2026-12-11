/* The host side's Mach plumbing for wine-mac-builds' app-embedded protocol, version 1.
 *
 * app_embedded_protocol.h is the protocol's header, copied from wine-mac-builds'
 * docs/app-embedded-protocol.h byte for byte: update it by copying the file again, never by
 * editing it. This file adds what Swift can't do neatly: sending and receiving one
 * message (a header, an optional port descriptor, the kind and serial, the payload), the
 * bootstrap service, the sender's audit token and a process's executable.
 *
 * docs/modules/wine.md § "A program's windows in the app's own" */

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

/* Asks for a dead-name notification on `watched` (a send right) sent to `notify`. */
kern_return_t wmh_notify_dead_name(mach_port_t watched, mach_port_t notify);

/* Sends one message to `destination`: kind, serial, `size` bytes of payload, and `port`
 * with `disposition` (MACH_MSG_TYPE_COPY_SEND, MOVE_SEND, MAKE_SEND) as its one descriptor
 * unless MACH_PORT_NULL. `timeout_ms` bounds the send; WMH_WAIT_FOREVER doesn't. */
kern_return_t wmh_send(mach_port_t destination, uint32_t kind, uint32_t serial,
                       const void *payload, uint32_t size, mach_port_t port,
                       mach_msg_type_name_t disposition, uint32_t timeout_ms);

/* Receives one message on `port`, waiting up to `timeout_ms` (0: don't wait). Copies up to
 * `capacity` bytes of its payload into `payload`, zeroing the rest of `capacity`. A port
 * descriptor's right is the caller's to keep or release; any further descriptors, and
 * messages that aren't the protocol's or a dead-name notification, are destroyed. */
kern_return_t wmh_receive(mach_port_t port, uint32_t timeout_ms, void *payload,
                          uint32_t capacity, struct wmh_received *out);

/* The executable of a process, as proc_pidpath gives it: the length, or 0. */
int wmh_process_path(pid_t pid, char *buffer, uint32_t size);

#endif /* WINE_HOST_PROTOCOL_H */
