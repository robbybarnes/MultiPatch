/*-
 * Copyright 2003-2005 Colin Percival
 * All rights reserved
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted providing that the following conditions 
 * are met:
 * 1. Redistributions of source code must retain the above copyright
 *    notice, this list of conditions and the following disclaimer.
 * 2. Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 *
 * THIS SOFTWARE IS PROVIDED BY THE AUTHOR ``AS IS'' AND ANY EXPRESS OR
 * IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
 * WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE
 * ARE DISCLAIMED.  IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR ANY
 * DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
 * DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS
 * OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION)
 * HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT,
 * STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING
 * IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE
 * POSSIBILITY OF SUCH DAMAGE.
 */

#if 0
__FBSDID("$FreeBSD: src/usr.bin/bsdiff/bspatch/bspatch.c,v 1.1 2005/08/06 01:59:06 cperciva Exp $");
#endif

#include <bzlib.h>
#include "MPProgress.h"
#include <stdlib.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <errno.h>
#include <limits.h>
#include <sys/stat.h>
#include <unistd.h>
#include <fcntl.h>

static off_t offtin(unsigned char *buf)
{
	off_t y;

	y=buf[7]&0x7F;
	y=y*256;y+=buf[6];
	y=y*256;y+=buf[5];
	y=y*256;y+=buf[4];
	y=y*256;y+=buf[3];
	y=y*256;y+=buf[2];
	y=y*256;y+=buf[1];
	y=y*256;y+=buf[0];

	if(buf[7]&0x80) y=-y;

	return y;
}

/* BZ2_bzRead, read and write take lengths that must fit an int on macOS, so transfer in chunks. */
static int bz_read_exact(BZFILE *bz, unsigned char *buf, off_t len, int *bz2err)
{
	while (len > 0) {
		int chunk = len > INT_MAX ? INT_MAX : (int)len;
		int got = BZ2_bzRead(bz2err, bz, buf, chunk);
		if (got != chunk || (*bz2err != BZ_OK && *bz2err != BZ_STREAM_END))
			return 0;
		buf += got;
		len -= got;
	}
	return 1;
}

/*
 * Confirms that a block holds no data beyond what the control triples consumed. Reaching the end
 * of the stream also verifies its bzip2 CRC, so a truncated or damaged patch is rejected.
 */
static int bz_finished(BZFILE *bz, int bz2err)
{
	unsigned char extra;
	if (bz2err == BZ_STREAM_END) return 1;
	return BZ2_bzRead(&bz2err, bz, &extra, 1) == 0 && bz2err == BZ_STREAM_END;
}

static int read_exact(int fd, unsigned char *buf, off_t len)
{
	while (len > 0) {
		ssize_t got = read(fd, buf, len > INT_MAX ? INT_MAX : (size_t)len);
		if (got < 0 && errno == EINTR) continue;
		if (got <= 0) return 0;
		buf += got;
		len -= got;
	}
	return 1;
}

static int write_exact(int fd, const unsigned char *buf, off_t len)
{
	while (len > 0) {
		ssize_t put = write(fd, buf, len > INT_MAX ? INT_MAX : (size_t)len);
		if (put < 0 && errno == EINTR) continue;
		if (put <= 0) return 0;
		buf += put;
		len -= put;
	}
	return 1;
}

/*
 * Returns 0 on success, 1 for an I/O failure, 2 for a corrupt patch and 5 when memory runs out.
 * The checks on control values follow the fix for CVE-2014-9862: lengths from the patch must be
 * non-negative, must fit the output, and position arithmetic must not overflow.
 */
int bspatch_perform(char* oldfile, char* newfile, char* patchfile)
{
	FILE *f = NULL, *cpf = NULL, *dpf = NULL, *epf = NULL;
	BZFILE *cpfbz2 = NULL, *dpfbz2 = NULL, *epfbz2 = NULL;
	int bz2err, cend = BZ_OK, dend = BZ_OK, eend = BZ_OK;
	int fd = -1;
	struct stat patchinfo;
	off_t oldsize, newsize, bzctrllen, bzdatalen;
	unsigned char header[32], buf[8];
	unsigned char *old = NULL, *new = NULL;
	off_t oldpos, newpos, ctrl[3], next, i;
	int result = 1;

	/*
	File format:
		0	8	"BSDIFF40"
		8	8	X
		16	8	Y
		24	8	sizeof(newfile)
		32	X	bzip2(control block)
		32+X	Y	bzip2(diff block)
		32+X+Y	???	bzip2(extra block)
	with control block a set of triples (x,y,z) meaning "add x bytes
	from oldfile to x bytes from the diff block; copy y bytes from the
	extra block; seek forwards in oldfile by z bytes".
	*/
	if ((f = fopen(patchfile, "r")) == NULL || fstat(fileno(f), &patchinfo))
		goto done;
	if (fread(header, 1, 32, f) < 32) {
		if (feof(f)) result = 2;
		goto done;
	}
	bzctrllen = offtin(header + 8);
	bzdatalen = offtin(header + 16);
	newsize = offtin(header + 24);
	/* Both compressed blocks must lie within the patch file. */
	if (memcmp(header, "BSDIFF40", 8) != 0 || bzctrllen < 0 || bzdatalen < 0 || newsize < 0 ||
	    bzctrllen > patchinfo.st_size - 32 || bzdatalen > patchinfo.st_size - 32 - bzctrllen) {
		result = 2;
		goto done;
	}

	/* Re-open the patch via libbzip2 at the start of each block. */
	if ((cpf = fopen(patchfile, "r")) == NULL || fseeko(cpf, 32, SEEK_SET) ||
	    (cpfbz2 = BZ2_bzReadOpen(&bz2err, cpf, 0, 0, NULL, 0)) == NULL)
		goto done;
	if ((dpf = fopen(patchfile, "r")) == NULL || fseeko(dpf, 32 + bzctrllen, SEEK_SET) ||
	    (dpfbz2 = BZ2_bzReadOpen(&bz2err, dpf, 0, 0, NULL, 0)) == NULL)
		goto done;
	if ((epf = fopen(patchfile, "r")) == NULL || fseeko(epf, 32 + bzctrllen + bzdatalen, SEEK_SET) ||
	    (epfbz2 = BZ2_bzReadOpen(&bz2err, epf, 0, 0, NULL, 0)) == NULL)
		goto done;

	if ((fd = open(oldfile, O_RDONLY, 0)) < 0 || (oldsize = lseek(fd, 0, SEEK_END)) < 0 ||
	    lseek(fd, 0, SEEK_SET) != 0)
		goto done;
	if (oldsize == INT64_MAX) { result = 5; goto done; }
	if ((old = malloc((size_t)oldsize + 1)) == NULL) { result = 5; goto done; }
	int loaded = read_exact(fd, old, oldsize);
	int closed_old = close(fd);
	fd = -1;
	if (!loaded || closed_old == -1) goto done;
	/* The header's size is untrusted. Report a failed allocation instead of exiting. */
	if (newsize == INT64_MAX || (new = malloc((size_t)newsize + 1)) == NULL) { result = 5; goto done; }

	result = 2;
	oldpos = 0; newpos = 0;
	while (newpos < newsize) {
		if (!MPReportProgress(newpos, newsize)) goto done;
		/* Read control data */
		for (i = 0; i <= 2; i++) {
			if (!bz_read_exact(cpfbz2, buf, 8, &cend)) goto done;
			ctrl[i] = offtin(buf);
		}

		/* Sanity-check */
		if (ctrl[0] < 0 || ctrl[0] > newsize - newpos || __builtin_add_overflow(oldpos, ctrl[0], &next))
			goto done;

		/* Read diff string and add old data to it */
		if (!bz_read_exact(dpfbz2, new + newpos, ctrl[0], &dend)) goto done;
		for (i = 0; i < ctrl[0]; i++)
			if ((oldpos + i >= 0) && (oldpos + i < oldsize))
				new[newpos + i] += old[oldpos + i];

		/* Adjust pointers */
		newpos += ctrl[0];
		oldpos = next;

		/* Sanity-check */
		if (ctrl[1] < 0 || ctrl[1] > newsize - newpos || __builtin_add_overflow(oldpos, ctrl[2], &next))
			goto done;

		/* Read extra string */
		if (!bz_read_exact(epfbz2, new + newpos, ctrl[1], &eend)) goto done;

		/* Adjust pointers */
		newpos += ctrl[1];
		oldpos = next;
	}

	if (!bz_finished(cpfbz2, cend) || !bz_finished(dpfbz2, dend) || !bz_finished(epfbz2, eend))
		goto done;

	/* Write the new file */
	result = 1;
	if ((fd = open(newfile, O_CREAT | O_TRUNC | O_WRONLY, 0666)) < 0 || !write_exact(fd, new, newsize))
		goto done;
	int closed = close(fd);
	fd = -1;
	if (closed == -1) goto done;
	result = 0;

done:
	if (cpfbz2) BZ2_bzReadClose(&bz2err, cpfbz2);
	if (dpfbz2) BZ2_bzReadClose(&bz2err, dpfbz2);
	if (epfbz2) BZ2_bzReadClose(&bz2err, epfbz2);
	if (f) fclose(f);
	if (cpf) fclose(cpf);
	if (dpf) fclose(dpf);
	if (epf) fclose(epf);
	if (fd >= 0) close(fd);
	free(new);
	free(old);
	return result;
}
