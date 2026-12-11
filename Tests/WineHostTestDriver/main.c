// wine-host-test-driver: a stand-in for Wine's Mac driver in a process of its own, so the
// host's rights can be checked across two rights spaces (WineHostKitTests). Never shipped.
//
//   wine-host-test-driver <service> [--forge-service <name>]
//
// It looks the service up, first sending it a forged dead-name notification naming <name>
// with --forge-service, then sends hello with its own receive port and prints
// `hello <version> <features>`. Then it reads commands, one a line, answering each with a
// line, until its input ends:
//
//   forge <name>           a forged dead-name notification naming <name>, as the kernel's
//                          but sent by this process, to the host's connection port
//   forge-complex <name>   the same, complex, carrying a send-once right to its replies port
//   forge-long <name>      the same, 8 bytes longer
//   reply-ports <count>    <count> window_destroy messages, each with a send-once reply
//                          right to its replies port
//   send-once-descriptor   a surface_add whose descriptor is a send-once right to its replies
//                          port, not a send right
//   receive-descriptor     a surface_add whose descriptor is a receive right of its own
//   receive-gone           `dead` once the receive right it sent is destroyed, else `alive`
//   mark <window>          a window_destroy naming <window>, which the test waits for
//   sorights               the send-once rights to its replies port that still exist, once
//                          the notifications of those destroyed are received
//   hello-again            hello again, with another receive port: `hello <version>`
#include <mach/mach.h>
#include <mach/notify.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include "WineHostProtocol.h"

static mach_port_t service = MACH_PORT_NULL;
static mach_port_t host = MACH_PORT_NULL;
static mach_port_t replies = MACH_PORT_NULL;
static mach_port_t sentReceive = MACH_PORT_NULL;

static unsigned hello(uint32_t *features) {
  mach_port_t port;
  if (wmh_port_make(&port) != KERN_SUCCESS) return 0;
  struct wmh_hello message;
  memset(&message, 0, sizeof(message));
  message.protocol_version = WMH_PROTOCOL_VERSION;
  message.features = 0x1f;
  message.pid = getpid();
  strcpy(message.exe_name, "Outside.exe");
  if (wmh_send(service, WMH_KIND_HELLO, 0, &message, sizeof(message), port,
               MACH_MSG_TYPE_MAKE_SEND, 1000) != KERN_SUCCESS)
    return 0;
  struct wmh_hello_reply reply;
  struct wmh_received received;
  if (wmh_receive(port, MACH_PORT_NULL, 5000, &reply, sizeof(reply), &received) != KERN_SUCCESS)
    return 0;
  if (host == MACH_PORT_NULL) host = received.port;
  if (features) *features = reply.features;
  return reply.protocol_version;
}

// A dead-name notification as the kernel lays it out, sent to `to`.
static kern_return_t forge(mach_port_t to, mach_port_name_t name, int complex, int longer) {
  struct {
    mach_msg_header_t header;
    mach_msg_body_t body;
    mach_msg_port_descriptor_t port;
    NDR_record_t ndr;
    mach_port_name_t name;
    uint8_t extra[8];
  } complexMessage;
  struct {
    mach_msg_header_t header;
    NDR_record_t ndr;
    mach_port_name_t name;
    uint8_t extra[8];
  } simple;
  if (complex) {
    memset(&complexMessage, 0, sizeof(complexMessage));
    complexMessage.header.msgh_bits =
        MACH_MSGH_BITS(MACH_MSG_TYPE_COPY_SEND, 0) | MACH_MSGH_BITS_COMPLEX;
    complexMessage.header.msgh_size = (mach_msg_size_t)(sizeof(complexMessage) - 8);
    complexMessage.header.msgh_remote_port = to;
    complexMessage.header.msgh_id = MACH_NOTIFY_DEAD_NAME;
    complexMessage.body.msgh_descriptor_count = 1;
    complexMessage.port.name = replies;
    complexMessage.port.disposition = MACH_MSG_TYPE_MAKE_SEND_ONCE;
    complexMessage.port.type = MACH_MSG_PORT_DESCRIPTOR;
    complexMessage.ndr = NDR_record;
    complexMessage.name = name;
    return mach_msg(&complexMessage.header, MACH_SEND_MSG, complexMessage.header.msgh_size, 0,
                    MACH_PORT_NULL, 1000, MACH_PORT_NULL);
  }
  memset(&simple, 0, sizeof(simple));
  simple.header.msgh_bits = MACH_MSGH_BITS(MACH_MSG_TYPE_COPY_SEND, 0);
  simple.header.msgh_size = (mach_msg_size_t)(sizeof(simple) - (longer ? 0 : 8));
  simple.header.msgh_remote_port = to;
  simple.header.msgh_id = MACH_NOTIFY_DEAD_NAME;
  simple.ndr = NDR_record;
  simple.name = name;
  return mach_msg(&simple.header, MACH_SEND_MSG, simple.header.msgh_size, 0, MACH_PORT_NULL,
                  1000, MACH_PORT_NULL);
}

// A protocol message to the host: kind, a window_ref, an optional descriptor and reply right.
static kern_return_t send(uint32_t kind, uint32_t value, mach_port_t port,
                          mach_msg_type_name_t disposition, mach_port_t reply) {
  struct {
    mach_msg_header_t header;
    mach_msg_body_t body;
    mach_msg_port_descriptor_t port;
    struct wmh_header wmh;
    struct wmh_surface_add payload;
  } complexMessage;
  struct {
    mach_msg_header_t header;
    struct wmh_header wmh;
    struct wmh_window_ref payload;
  } simple;
  mach_msg_header_t *header;
  if (port != MACH_PORT_NULL) {
    memset(&complexMessage, 0, sizeof(complexMessage));
    header = &complexMessage.header;
    header->msgh_bits = MACH_MSGH_BITS_COMPLEX;
    header->msgh_size = sizeof(complexMessage);
    complexMessage.body.msgh_descriptor_count = 1;
    complexMessage.port.name = port;
    complexMessage.port.disposition = disposition;
    complexMessage.port.type = MACH_MSG_PORT_DESCRIPTOR;
    complexMessage.wmh.kind = kind;
    complexMessage.payload.surface = value;
    complexMessage.payload.width = 1;
    complexMessage.payload.height = 1;
    complexMessage.payload.pixel_format = WMH_PIXEL_BGRA8;
  } else {
    memset(&simple, 0, sizeof(simple));
    header = &simple.header;
    header->msgh_size = sizeof(simple);
    simple.wmh.kind = kind;
    simple.payload.window = value;
  }
  header->msgh_bits |= MACH_MSGH_BITS(MACH_MSG_TYPE_COPY_SEND,
                                      reply != MACH_PORT_NULL ? MACH_MSG_TYPE_MAKE_SEND_ONCE : 0);
  header->msgh_remote_port = host;
  header->msgh_local_port = reply;
  header->msgh_id = WMH_MSG_ID;
  return mach_msg(header, MACH_SEND_MSG, header->msgh_size, 0, MACH_PORT_NULL, 1000,
                  MACH_PORT_NULL);
}

// Receives and destroys whatever is queued on `port`.
static void drain(mach_port_t port) {
  struct {
    mach_msg_header_t header;
    uint8_t body[1024];
  } message;
  while (mach_msg(&message.header, MACH_RCV_MSG | MACH_RCV_TIMEOUT, 0, sizeof(message), port, 0,
                  MACH_PORT_NULL) == KERN_SUCCESS)
    mach_msg_destroy(&message.header);
}

static void answer(const char *line) {
  printf("%s\n", line);
  fflush(stdout);
}

static void answerResult(kern_return_t result) { answer(result == KERN_SUCCESS ? "ok" : "failed"); }

int main(int argc, char **argv) {
  if (argc < 2) return 64;
  if (wmh_look_up(argv[1], &service) != KERN_SUCCESS) return 69;
  if (mach_port_allocate(mach_task_self(), MACH_PORT_RIGHT_RECEIVE, &replies) != KERN_SUCCESS)
    return 71;
  if (argc >= 4 && strcmp(argv[2], "--forge-service") == 0)
    forge(service, (mach_port_name_t)strtoul(argv[3], NULL, 10), 0, 0);
  uint32_t features = 0;
  unsigned version = hello(&features);
  printf("hello %u %u\n", version, features);
  fflush(stdout);

  char line[256];
  while (fgets(line, sizeof(line), stdin)) {
    line[strcspn(line, "\n")] = 0;
    char *argument = strchr(line, ' ');
    unsigned long value = 0;
    if (argument) {
      *argument++ = 0;
      value = strtoul(argument, NULL, 10);
    }
    if (strcmp(line, "forge") == 0) {
      answerResult(forge(host, (mach_port_name_t)value, 0, 0));
    } else if (strcmp(line, "forge-complex") == 0) {
      answerResult(forge(host, (mach_port_name_t)value, 1, 0));
    } else if (strcmp(line, "forge-long") == 0) {
      answerResult(forge(host, (mach_port_name_t)value, 0, 1));
    } else if (strcmp(line, "reply-ports") == 0) {
      kern_return_t result = KERN_SUCCESS;
      for (unsigned long i = 0; i < value && result == KERN_SUCCESS; i++)
        result = send(WMH_KIND_WINDOW_DESTROY, 0, MACH_PORT_NULL, 0, replies);
      answerResult(result);
    } else if (strcmp(line, "send-once-descriptor") == 0) {
      answerResult(send(WMH_KIND_SURFACE_ADD, 9, replies, MACH_MSG_TYPE_MAKE_SEND_ONCE,
                        MACH_PORT_NULL));
    } else if (strcmp(line, "receive-descriptor") == 0) {
      wmh_port_make(&sentReceive);
      answerResult(send(WMH_KIND_SURFACE_ADD, 10, sentReceive, MACH_MSG_TYPE_MOVE_RECEIVE,
                        MACH_PORT_NULL));
    } else if (strcmp(line, "receive-gone") == 0) {
      mach_port_type_t type = 0;
      mach_port_type(mach_task_self(), sentReceive, &type);
      answer(type & MACH_PORT_TYPE_DEAD_NAME ? "dead" : "alive");
    } else if (strcmp(line, "mark") == 0) {
      answerResult(send(WMH_KIND_WINDOW_DESTROY, (uint32_t)value, MACH_PORT_NULL, 0,
                        MACH_PORT_NULL));
    } else if (strcmp(line, "sorights") == 0) {
      // A send-once right the host destroyed comes back as a send-once notification, which
      // holds the right until it's received here.
      drain(replies);
      mach_port_status_t status;
      mach_msg_type_number_t count = MACH_PORT_RECEIVE_STATUS_COUNT;
      mach_port_get_attributes(mach_task_self(), replies, MACH_PORT_RECEIVE_STATUS,
                               (mach_port_info_t)&status, &count);
      printf("%u\n", status.mps_sorights);
      fflush(stdout);
    } else if (strcmp(line, "hello-again") == 0) {
      printf("hello %u\n", hello(NULL));
      fflush(stdout);
    } else {
      answer("unknown");
    }
  }
  return 0;
}
