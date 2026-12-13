/*
 *     ApplyPPF3.c (Linux Version)
 *     written by Icarus/Paradox
 *
 *     Big Endian support by Hu Kares.
 *
 *     Applies PPF1.0, PPF2.0 & PPF3.0 Patches (including PPF3.0 Undo support)
 *     Feel free to use this source in and for your own
 *     programms.
 *
 *     To compile enter:
 *     gcc -D_LARGEFILE_SOURCE -D_FILE_OFFSET_BITS=64 -D_LARGEFILE64_SOURCE applyppf3_linux.c
 *
 */

#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#include <fcntl.h>
#include <sys/types.h>
#include <sys/stat.h>
#include "ppf3.h"
#include "MPProgress.h"

#if defined(__APPLE__) || defined (MACOSX)

//////////////////////////////////////////////////////////////////////
// fseeko is already 64 bit for Darwin/MacOS X!
// fseeko64 undefined for Darwin/MacOS X!

#define	fseeko64		fseeko

//////////////////////////////////////////////////////////////////////
// ftellko is already 64 bit for Darwin/MacOS X!
// ftello64 undefined for Darwin/MacOS X!

#define	ftello64		ftello

//////////////////////////////////////////////////////////////////////
// "off_t" is already 64 bit for Darwin/MacOS X!
// "__off64_t" undefined for Darwin/MacOS X!

typedef	off_t			__off64_t;

#endif /* __APPLE__ || MACOSX */

//////////////////////////////////////////////////////////////////////
// Macros for little to big Endian conversion.

#ifdef __BIG_ENDIAN__

#define Endian16_Swap(value)	(value = (((((unsigned short) value) << 8) & 0xFF00)  | \
((((unsigned short) value) >> 8) & 0x00FF)))

#define Endian32_Swap(value)    (value = (((((unsigned long) value) << 24) & 0xFF000000)  | \
((((unsigned long) value) <<  8) & 0x00FF0000)  | \
((((unsigned long) value) >>  8) & 0x0000FF00)  | \
((((unsigned long) value) >> 24) & 0x000000FF)))

#define Endian64_Swap(value)	(value = (((((unsigned long long) value) << 56) & 0xFF00000000000000ULL)  | \
((((unsigned long long) value) << 40) & 0x00FF000000000000ULL)  | \
((((unsigned long long) value) << 24) & 0x0000FF0000000000ULL)  | \
((((unsigned long long) value) <<  8) & 0x000000FF00000000ULL)  | \
((((unsigned long long) value) >>  8) & 0x00000000FF000000ULL)  | \
((((unsigned long long) value) >> 24) & 0x0000000000FF0000ULL)  | \
((((unsigned long long) value) >> 40) & 0x000000000000FF00ULL)  | \
((((unsigned long long) value) >> 56) & 0x00000000000000FFULL)))

#else

#define	Endian16_Swap(value)
#define	Endian32_Swap(value)
#define	Endian64_Swap(value)

#endif /* __BIG_ENDIAN__ */

#define APPLY 1
#define UNDO 2
// Reject hostile offsets far beyond the target file (prevents TB-scale sparse-file DoS).
#define PPF_MAX_GROWTH ((__off64_t)(64LL * 1024 * 1024))

//////////////////////////////////////////////////////////////////////
// Used prototypes.
static int	PPFVersion(FILE *ppf);
static int	OpenFiles(const char* file1, const char* file2, FILE **binOut, FILE **ppfOut);
static int	ParseFileId(FILE *ppf, int ppfver, __off64_t patchSize, __off64_t *dizBytes);
static int	ApplyPPF1Patch(FILE *ppf, FILE *bin);
static int	ApplyPPF2Patch(FILE *ppf, FILE *bin);
static int	ApplyPPF3Patch(FILE *ppf, FILE *bin, char mode);

int applyPPF(const char* binFile, const char* patchFile){
    FILE *bin = NULL, *ppf = NULL;
    int x;
    if(OpenFiles(binFile, patchFile, &bin, &ppf)) return(PPFERROR_FAILED_TO_OPEN);
    x=PPFVersion(ppf);
    if(x){
        if(x==1){ x = ApplyPPF1Patch(ppf, bin); }
        if(x==2){ x = ApplyPPF2Patch(ppf, bin); }
        if(x==3){ x = ApplyPPF3Patch(ppf, bin, APPLY); }
    }
    else{
        x = PPFERROR_VERSION_UNSUPPORTED;
    }
    // Keep the first, most specific error. Stream errors on the output are write failures.
    if (!x && ferror(ppf)) x = PPFERROR_FAILED_TO_OPEN;
    if (!x && ferror(bin)) x = PPFERROR_WRITE_FAILED;
    if (fclose(bin) && !x) x = PPFERROR_WRITE_FAILED;
    fclose(ppf);
    return(x);
}

int applyppf3_main(int argc, char **argv){
    FILE *bin = NULL, *ppf = NULL;
    int x;
#ifndef NO_PRINTF
    printf("ApplyPPF v3.0 by =Icarus/Paradox= %s\n", __DATE__);
#ifdef __BIG_ENDIAN__
    printf("Big Endian support by =Hu Kares=\n\n");			// <Hu Kares> sum credz
#endif /* __BIG_ENDIAN__ */
#endif
    if(argc!=4){
#ifndef NO_PRINTF
        printf("Usage: ApplyPPF <command> <binfile> <patchfile>\n");
        printf("<Commands>\n");
        printf("  a : apply PPF1/2/3 patch\n");
        printf("  u : undo patch (PPF3 only)\n");
        
        printf("\nExample: ApplyPPF.exe a game.bin patch.ppf\n");
#endif
        return(0);
    }
    
    switch(*argv[1]){
        case 'a'	:	if(OpenFiles(argv[2], argv[3], &bin, &ppf)) return(0);
            x=PPFVersion(ppf);
            if(x){
                if(x==1){ ApplyPPF1Patch(ppf, bin); break; }
                if(x==2){ ApplyPPF2Patch(ppf, bin); break; }
                if(x==3){ ApplyPPF3Patch(ppf, bin, APPLY); break; }
            } else{ break; }
            break;
        case 'u'	:	if(OpenFiles(argv[2], argv[3], &bin, &ppf)) return(0);
            x=PPFVersion(ppf);
            if(x){
                if(x!=3){
#ifndef NO_PRINTF
                    printf("Undo function is supported by PPF3.0 only\n");
#endif
                } else {
                    ApplyPPF3Patch(ppf, bin, UNDO);
                }
            } else{ break; }
            break;
        default		:
#ifndef NO_PRINTF
            printf("Error: unknown command: \"%s\"\n",argv[1]);
#endif
            return(0);
            break;
    }
    
    fclose(bin);
    fclose(ppf);
    return(0);
}

//////////////////////////////////////////////////////////////////////
// Applies a PPF1.0 patch.
static int ApplyPPF1Patch(FILE *ppf, FILE *bin){
    char desc[51];
    unsigned char ppfmem[256];
    uint32_t pos;
    __off64_t count, seekpos, binSize;
    unsigned char anz;
        
    if(fseeko64(ppf, 0, SEEK_END) || (count=ftello64(ppf)) < 56) return PPFERROR_PATCH_CORRUPT;
    if(fseeko64(bin, 0, SEEK_END) || (binSize=ftello64(bin)) < 0) return PPFERROR_FAILED_TO_OPEN;
    if(fseeko64(ppf, 6, SEEK_SET) || fread(desc, 1, 50, ppf) != 50) return PPFERROR_PATCH_CORRUPT;
    desc[50]=0;
#ifndef NO_PRINTF
    printf("Patchfile is a PPF1.0 patch. Patch Information:\n");
    printf("Description : %s\n",desc);
    printf("File_id.diz : no\n");
    
    printf("Patching... "); fflush(stdout);
#endif
    __off64_t patchSize = count;
    count-=56;
    seekpos=56;
#ifndef NO_PRINTF
    printf("Patching ... ");
#endif
    
    // A truncated or inconsistent patch must fail instead of looping or applying part of itself.
    unsigned records = 0;
    while(count>0){
        if ((records++ % 256) == 0 && !MPReportProgress(patchSize - count, patchSize)) return PPFERROR_WRITE_FAILED;
        if(fseeko64(ppf, seekpos, SEEK_SET) || fread(&pos, 1, 4, ppf)!=4 || fread(&anz, 1, 1, ppf)!=1) return PPFERROR_PATCH_CORRUPT;
        Endian32_Swap (pos);			// <Hu Kares> little to big endian
        if((__off64_t)pos > binSize + PPF_MAX_GROWTH || count<5+anz || fread(ppfmem, 1, anz, ppf)!=anz) return PPFERROR_PATCH_CORRUPT;
        if(fseeko64(bin, (__off64_t)pos, SEEK_SET) || fwrite(ppfmem, 1, anz, bin)!=anz) return PPFERROR_WRITE_FAILED;
        seekpos=seekpos+5+anz;
        count=count-5-anz;
    }
    if(count!=0) return PPFERROR_PATCH_CORRUPT;
    
#ifndef NO_PRINTF
    printf("successful.\n");
#endif
    return 0;
}

//////////////////////////////////////////////////////////////////////
// Applies a PPF2.0 patch.
static int ApplyPPF2Patch(FILE *ppf, FILE *bin){
    char desc[51], in;
    char binblock[1024], ppfblock[1024];
    unsigned char ppfmem[256];
    uint32_t obinlen, pos;
    __off64_t binlen, patchSize, count, seekpos, dizBytes = 0;
    unsigned char anz;
    
    if(fseeko64(ppf, 0, SEEK_END) || (patchSize=ftello64(ppf)) < 1084) return PPFERROR_PATCH_CORRUPT;
    if(fseeko64(ppf, 6, SEEK_SET) || fread(desc, 1, 50, ppf) != 50) return PPFERROR_PATCH_CORRUPT;
    desc[50]=0;
#ifndef NO_PRINTF
    printf("Patchfile is a PPF2.0 patch. Patch Information:\n");
    printf("Description : %s\n",desc);
    printf("File_id.diz : ");
#endif
    if(ParseFileId(ppf, 2, patchSize, &dizBytes)) return PPFERROR_PATCH_CORRUPT;
#ifndef NO_PRINTF
    if(!dizBytes) printf("not available\n");
#endif
    
    if(fseeko64(ppf, 56, SEEK_SET) || fread(&obinlen, 1, 4, ppf) != 4) return PPFERROR_PATCH_CORRUPT;
    Endian32_Swap (obinlen);		// <Hu Kares> little to big endian
    if(fseeko64(bin, 0, SEEK_END) || (binlen=ftello64(bin)) < 0) return PPFERROR_FAILED_TO_OPEN;
    if((__off64_t)obinlen!=binlen){
#ifndef NO_PRINTF
        printf("The size of the bin file isn't correct, continue ? (y/n): "); fflush(stdout);
        in=getc(stdin);
#else
        in = 'n'; //TBD - Perhaps hook this to a variable
#endif
        if(in!='y'&&in!='Y'){
#ifndef NO_PRINTF
            printf("Aborted...\n");
#endif
            return PPFERROR_WRONG_INPUT_SIZE;
        }
    }
    
    if(fseeko64(ppf, 60, SEEK_SET) || fread(ppfblock, 1, 1024, ppf) != 1024) return PPFERROR_PATCH_CORRUPT;
    if(fseeko64(bin, 0x9320, SEEK_SET) || fread(binblock, 1, 1024, bin) != 1024) return PPFERROR_PATCH_VALIDATION_FAILED;
    in=memcmp(ppfblock, binblock, 1024);
    if(in!=0){
#ifndef NO_PRINTF
        printf("Binblock/Patchvalidation failed. continue ? (y/n): "); fflush(stdout);
        
#if defined(__APPLE__) || defined (MACOSX)
        
        if((__off64_t)obinlen!=binlen) {		// <Hu Kares> required, since fflush doesn't flush '\n'!
            in=getc(stdin);
        }
        
#endif /* __APPLE__ || MACOSX */
        
        in=getc(stdin);
#else
        in='n'; //TBD - Configurable?
#endif
        if(in!='y'&&in!='Y'){
#ifndef NO_PRINTF
            printf("Aborted...\n");
#endif
            return PPFERROR_PATCH_VALIDATION_FAILED;
        }
    }
    
#ifndef NO_PRINTF
    printf("Patching... "); fflush(stdout);
#endif
    seekpos=1084;
    count=patchSize - 1084;
    if(count < 0) return PPFERROR_PATCH_CORRUPT;
    
    // A truncated or inconsistent patch must fail instead of looping or applying part of itself.
    unsigned records = 0;
    while(count>0){
        if ((records++ % 256) == 0 && !MPReportProgress(patchSize - count, patchSize)) return PPFERROR_WRITE_FAILED;
        // A trailer is only a trailer at a record boundary. Its bytes may also occur in a payload.
        if(count == dizBytes) return 0;
        if(fseeko64(ppf, seekpos, SEEK_SET) || fread(&pos, 1, 4, ppf)!=4 || fread(&anz, 1, 1, ppf)!=1) return PPFERROR_PATCH_CORRUPT;
        Endian32_Swap (pos);			// <Hu Kares> little to big endian
        if((__off64_t)pos > binlen + PPF_MAX_GROWTH || count<5+anz || fread(ppfmem, 1, anz, ppf)!=anz) return PPFERROR_PATCH_CORRUPT;
        if(fseeko64(bin, (__off64_t)pos, SEEK_SET) || fwrite(ppfmem, 1, anz, bin)!=anz) return PPFERROR_WRITE_FAILED;
        seekpos=seekpos+5+anz;
        count=count-5-anz;
    }
    if(count!=0) return PPFERROR_PATCH_CORRUPT;
    
#ifndef NO_PRINTF
    printf("successful.\n");
#endif
    return 0;
}
//////////////////////////////////////////////////////////////////////
// Applies a PPF3.0 patch.
static int ApplyPPF3Patch(FILE *ppf, FILE *bin, char mode){
    char desc[51], imagetype=0, in;
    char binblock[1024], ppfblock[1024];
    unsigned char ppfmem[256];
    unsigned char	undo=0, blockcheck=0;
    __off64_t offset, count, patchSize, binSize, dizBytes = 0;			// <Hu Kares> count has to be 64 bit!
    unsigned int seekpos;
    unsigned char anz=0;
    
    if(fseeko64(ppf, 0, SEEK_END) || (patchSize=ftello64(ppf)) < 60) return PPFERROR_PATCH_CORRUPT;
    if(fseeko64(bin, 0, SEEK_END) || (binSize=ftello64(bin)) < 0) return PPFERROR_FAILED_TO_OPEN;
    if(fseeko64(ppf, 6, SEEK_SET) || fread(desc, 1, 50, ppf) != 50) return PPFERROR_PATCH_CORRUPT;
    desc[50]=0;
#ifndef NO_PRINTF
    printf("Patchfile is a PPF3.0 patch. Patch Information:\n");
    printf("Description : %s\n",desc);
    printf("File_id.diz : ");
#endif
    
    if(ParseFileId(ppf, 3, patchSize, &dizBytes)) return PPFERROR_PATCH_CORRUPT;
#ifndef NO_PRINTF
    if(!dizBytes) printf("not available\n");
#endif
    
    if(fseeko64(ppf, 56, SEEK_SET) || fread(&imagetype, 1, 1, ppf) != 1 ||
       fread(&blockcheck, 1, 1, ppf) != 1 || fread(&undo, 1, 1, ppf) != 1) return PPFERROR_PATCH_CORRUPT;
    
    if(mode==UNDO){
        if(!undo){
#ifndef NO_PRINTF
            printf("Error: no undo data available\n");
#endif
            return PPFERROR_NO_UNDO_DATA;
        }
    }
    
    seekpos = blockcheck ? 1084 : 60;
    count = patchSize - seekpos;
    if(count < 0) return PPFERROR_PATCH_CORRUPT;

    if(blockcheck){
        if(fseeko64(ppf, 60, SEEK_SET) || fread(ppfblock, 1, 1024, ppf) != 1024) return PPFERROR_PATCH_CORRUPT;
        if(fseeko64(bin, imagetype ? 0x80A0 : 0x9320, SEEK_SET) ||
           fread(binblock, 1, 1024, bin) != 1024) return PPFERROR_PATCH_VALIDATION_FAILED;
        in=memcmp(ppfblock, binblock, 1024);
        if(in!=0){
#ifndef NO_PRINTF
            printf("Binblock/Patchvalidation failed. continue ? (y/n): "); fflush(stdout);
            in=getc(stdin);
#else
            in='n'; //TBD - Configurable?
#endif
            if(in!='y'&&in!='Y'){
#ifndef NO_PRINTF
                printf("Aborted...\n");
#endif
                return PPFERROR_PATCH_VALIDATION_FAILED;
            }
        }
    }
    
#ifndef NO_PRINTF
    printf("Patching ... ");
#endif
    if(fseeko64(ppf, seekpos, SEEK_SET)) return PPFERROR_PATCH_CORRUPT;
    // A truncated or inconsistent patch must fail instead of looping or applying part of itself.
    unsigned records = 0;
    while(count>0){
        if ((records++ % 256) == 0 && !MPReportProgress(patchSize - count, patchSize)) return PPFERROR_WRITE_FAILED;
        // A trailer is only a trailer at a record boundary. Its bytes may also occur in a payload.
        if(count == dizBytes) return 0;
        __off64_t record;
        if(fread(&offset, 1, 8, ppf)!=8 || fread(&anz, 1, 1, ppf)!=1) return PPFERROR_PATCH_CORRUPT;
        Endian64_Swap(offset);			// <Hu Kares> little to big endian
        record=9+(__off64_t)anz*(undo ? 2 : 1);
        if(offset<0 || offset > INT64_MAX - anz || offset > binSize + PPF_MAX_GROWTH || count<record)
            return PPFERROR_PATCH_CORRUPT;

        if(mode==APPLY){
            if(fread(ppfmem, 1, anz, ppf)!=anz || (undo && fseeko64(ppf, anz, SEEK_CUR))) return PPFERROR_PATCH_CORRUPT;
        }
        else if(mode==UNDO){
            if(fseeko64(ppf, anz, SEEK_CUR) || fread(ppfmem, 1, anz, ppf)!=anz) return PPFERROR_PATCH_CORRUPT;
        }

        if(fseeko64(bin, offset, SEEK_SET) || fwrite(ppfmem, 1, anz, bin)!=anz) return PPFERROR_WRITE_FAILED;
        count-=record;
    }
    if(count!=0) return PPFERROR_PATCH_CORRUPT;
    
#ifndef NO_PRINTF
    printf("successful.\n");
#endif
    return 0;
}


//////////////////////////////////////////////////////////////////////
// Parses optional File_Id.diz trailer of a PPF2.0 / PPF3.0 patch.
// Sets *dizBytes to the total trailer size (0 if absent). Returns -1 if malformed.
static int ParseFileId(FILE *ppf, int ppfver, __off64_t patchSize, __off64_t *dizBytes){
    const char begin[] = "@BEGIN_FILE_ID.DIZ", end[] = "@END_FILE_ID.DIZ";
    const int lenidx = (ppfver == 2) ? 4 : 2;
    const size_t prefix = sizeof(begin) - 1, suffix = sizeof(end) - 1;
    unsigned char trailer[sizeof(end) - 1 + 4];
    *dizBytes = 0;
    if (patchSize < (__off64_t)(prefix + suffix + lenidx)) return 0;
    if (fseeko64(ppf, -(__off64_t)(suffix + lenidx), SEEK_END) ||
        fread(trailer, 1, suffix + lenidx, ppf) != suffix + lenidx) return -1;
    if (memcmp(trailer, end, suffix)) return 0;
    uint32_t idlen = 0;
    for (int i = lenidx - 1; i >= 0; --i) idlen = (idlen << 8) | trailer[suffix + i];
    __off64_t total = prefix + idlen + suffix + lenidx;
    if (idlen > 3072 || total > patchSize) return 0;
    char marker[sizeof(begin) - 1];
    if (fseeko64(ppf, patchSize - total, SEEK_SET) || fread(marker, 1, prefix, ppf) != prefix) return -1;
    if (memcmp(marker, begin, prefix)) return 0;
    *dizBytes = total;
    return 0;
}

//////////////////////////////////////////////////////////////////////
// Check what PPF version we have.
// Return: 0 - File is no PPF.
// Return: 1 - File is a PPF1.0
// Return: 2 - File is a PPF2.0
// Return: 3 - File is a PPF3.0
static int PPFVersion(FILE *ppf){
    uint32_t magic = 0;
    
    if(fseeko64(ppf,0,SEEK_SET) || fread(&magic, 1, 4, ppf) != 4) return 0;
    Endian32_Swap (magic);				// <Hu Kares> little to big endian
    switch(magic){
        case '1FPP'		:	return(1);
        case '2FPP'		:	return(2);
        case '3FPP'		:	return(3);
#ifndef NO_PRINTF
        default			:   printf("Error: patchfile is no ppf patch\n"); break;
#endif
    }
    
    return(0);
}


//////////////////////////////////////////////////////////////////////
// Open all needed files.
// Return: 0 - Successful
// Return: 1 - Failed.
static int OpenFiles(const char* file1, const char* file2, FILE **binOut, FILE **ppfOut){
    FILE *bin = fopen(file1, "rb+");
    if(!bin){
#ifndef NO_PRINTF
        printf("Error: cannot open file '%s' ",file1);
#endif
        return(1);
    }
    
    FILE *ppf = fopen(file2, "rb");
    if(!ppf){
#ifndef NO_PRINTF
        printf("Error: cannot open file '%s' ",file2);
#endif
        fclose(bin);
        return(1);
    }
    
    *binOut = bin;
    *ppfOut = ppf;
    return(0);
}
