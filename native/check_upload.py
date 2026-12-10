import re, sys
def accepted(status, output):
    return status == 0 and not re.search(r'UPLOAD FAILED|Failed to upload|Validation failed|\bERROR\s*:',output,re.I) and bool(re.search(r'UPLOAD SUCCEEDED|No errors uploading|Successfully uploaded',output,re.I))
if __name__ == "__main__":
    if sys.argv[1:] == ["--self-test"]:
        assert accepted(0,"UPLOAD SUCCEEDED")
        assert not accepted(0,"UPLOAD FAILED with 4 errors")
        assert not accepted(1,"UPLOAD SUCCEEDED")
        assert not accepted(0,"unknown response")
        assert not accepted(0,"UPLOAD SUCCEEDED\nValidation failed")
        print("PASS upload gate regression 5/5")
    else:
        if not accepted(int(sys.argv[1]),open(sys.argv[2]).read()):
            sys.exit("FAIL Apple upload not confirmed")
        print("PASS upload accepted; Apple processing pending")
