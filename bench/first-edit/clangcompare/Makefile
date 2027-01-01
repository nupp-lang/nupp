.PHONY: objects
objects: loops.o weights.o

%.o: %.c loops.h
	$(CC) $(CFLAGS) -c $< -o $@
