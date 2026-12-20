let id="abcdefghij1"
precondition(Clip.parse("https://youtu.be/"+id+"?t=25")==id)
precondition(Clip.parse("https://www.youtube.com/watch?v="+id)==id)
precondition(Clip.parse("https://youtube.com/shorts/"+id)==id)
precondition(Clip.parse("https://notyoutube.com/watch?v="+id)==nil)
let html = #"var ytInitialData = {"contents":[{"videoRenderer":{"videoId":"abcdefghij1","title":{"runs":[{"text":"Тест"}]}}}]};</script>"#
precondition(Clip.results(html).first?.title=="Тест")
precondition(Clip.results("empty").isEmpty)
print("Search and URL tests passed")
