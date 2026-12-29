// The parts of libarchive this app uses, declared here so that Swift sees nothing else of it.
// Signatures are those of archive.h and archive_entry.h in ../libarchive.
#ifndef CARCHIVE_H
#define CARCHIVE_H
#include <stddef.h>
#include <stdint.h>
#include <sys/types.h>

struct archive;
struct archive_entry;

#define CARCHIVE_EOF 1
#define CARCHIVE_OK 0
#define CARCHIVE_WARN (-20)

struct archive *archive_read_new(void);
int archive_read_support_format_rar(struct archive *);
int archive_read_support_format_rar5(struct archive *);
int archive_read_support_format_7zip(struct archive *);
int archive_read_support_format_zip(struct archive *);
int archive_read_open_memory(struct archive *, const void *buff, size_t size);
int archive_read_open_fd(struct archive *, int fd, size_t block_size);
int archive_read_next_header(struct archive *, struct archive_entry **);
ssize_t archive_read_data(struct archive *, void *, size_t);
int archive_read_free(struct archive *);
const char *archive_error_string(struct archive *);
const char *archive_entry_pathname(struct archive_entry *);
const char *archive_entry_pathname_utf8(struct archive_entry *);
int64_t archive_entry_size(struct archive_entry *);
mode_t archive_entry_filetype(struct archive_entry *);
int archive_entry_is_encrypted(struct archive_entry *);

uint32_t carchive_crc32(const void *bytes, size_t length);
#endif
